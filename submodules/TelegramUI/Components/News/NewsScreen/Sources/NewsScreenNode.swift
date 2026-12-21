import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ComponentFlow
import ComponentDisplayAdapters
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import SearchUI
import SearchBarNode
import ChatListHeaderComponent
import NavigationBarComponent
import ChatListTitleView
import EdgeEffect
import CoreList
import MotionBake
import CoreListComponentHost
import SideColumnLayout
import NewsFeedSupport
import NewsFeedComponents
import UndoUI
import Pasteboard
import TranslateUI
import Speak

/// What a post row's context menu offers (the design of 2026-11-27): For you's votes and Share, over a preview of
/// the post.
struct NewsPostMenu {
    enum Preview {
        /// A compact row: the channel's chat at the post, as the chat list's previews; a tap on it opens the chat.
        case chat(peer: EnginePeer, messageId: EngineMessage.Id)
        /// An expanded row: the post whole on a card (`NewsPostPreviewController`).
        case card(NewsFeedPostComponent)
    }

    let preview: Preview
    let hasFeedbackActions: Bool
    /// The row is For you's: a chat its preview opens offers Add to News (`opensFromNewsForYou`).
    let isForYou: Bool
    /// The translation the chat preview shows, as the row shows the post (`NewsScreenNode.chatTranslationVisit`).
    let translationVisit: ChatTranslationVisit?
    let interesting: () -> Void
    let notInterested: () -> Void
    let share: () -> Void
    /// The chat preview tapped through: the post was opened (`open_post`).
    let openedFromPreview: () -> Void
    /// The card's read (`.card` only): reading in the card counts toward the post's read.
    let cardRead: NewsPostCardRead?
    /// For you's translation of the post, when it has one to show (`NewsForYouTranslation.menuState`).
    let translation: Translation?

    struct Translation {
        /// The post shows its translation: the item is Show Original; else Show Translation.
        let isTranslated: Bool
        let toggle: () -> Void
    }
}

/// A post's card read by its row's list (`NewsReadMetrics.setPreview`): the card's geometry while the menu is open
/// (nil when it closes), and the card's touches and scrolling as the read's input.
struct NewsPostCardRead {
    let update: (NewsPreviewGeometry?) -> Void
    let userActivity: () -> Void
}

/// A sponsored post's menu: Sponsor Info, Copy, About This Ad, Report Ad, over the ad's card.
struct NewsAdMenu {
    let ad: NewsFeedAd
    let card: NewsFeedPostComponent
    /// Reported, or its ads hidden: the ad leaves the feed.
    let remove: () -> Void
}

/// A page's layer above the header's edges: it takes no touch of its own, so the touches it does not give a child
/// reach the header and the list beneath.
private final class NewsPageOverlayView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}

/// The feed event a link opened from a post reports, by what it resolved to: `open_iv` for a page with Instant View
/// (telegra.ph), otherwise `open_link` that leaves Telegram (`external`, a web page) or opens inside it (`in_app`).
private func newsFeedLinkAction(_ resolved: ResolvedUrl) -> EngineFeedAction {
    switch resolved {
    case .externalUrl, .urlAuth:
        return .openLink(.external)
    case .instantView:
        return .openInstantView
    default:
        return .openLink(.inApp)
    }
}

final class NewsScreenNode: ASDisplayNode, ASGestureRecognizerDelegate {
    private let context: AccountContext
    private weak var controller: NewsScreen?
    /// What the card's selection is reading aloud (Speak), kept until it ends.
    private var currentSpeechHolder: SpeechSynthesizerHolder?
    private var presentationData: PresentationData

    let headerView = NewsHeaderView()
    private let listsContainerNode = ASDisplayNode()
    private let forYouList = NewsFeedListView()
    /// Replaced by a jump to the newest posts, which slides a new list in over the old one's way out.
    private var addedList = NewsFeedListView()
    /// The Added page's layer above the header's edges, laid out as the page is: the pill is pinned under the header
    /// and never overlaps it, so it is drawn over the edge effect rather than through it.
    private let addedOverlayView = NewsPageOverlayView()
    private let pill = ComponentView<Empty>()
    /// For you's page layer, as Added's: its New posts pill counts the posts an open's refresh put above the screen.
    private let forYouOverlayView = NewsPageOverlayView()
    private let forYouPill = ComponentView<Empty>()
    private let edgeEffectView = EdgeEffectView()

    private let forYou: NewsForYouFeedBinding
    private let added: NewsAddedFeedBinding
    private var addedRows = NewsAddedFeedBinding.Rows(items: [], positions: [:], firstUnreadItemIndex: nil)
    /// Each list's skeleton on screen before its page's stored posts are first read.
    private var forYouSkeletonFloor = NewsListSkeletonFloor()
    /// `newPostsCountText`'s pack format for the strings it was read from.
    private var newPostsCountFormat: (strings: PresentationStrings, format: String?)?
    private var addedSkeletonFloor = NewsListSkeletonFloor()
    /// The pull-to-refresh drop (spec): its model, ticked while anything moves.
    private let refreshController = NewsRefreshController()
    private var forYouHasPosts = false
    private var addedHasPosts = false
    private var pendingAddedReposition = false
    /// The jump to the newest posts the Added list last showed.
    private var appliedAddedJump: NewsAddedFeedBinding.Jump?
    /// The user dragged the Added list since it was last positioned: a late window replacement must not
    /// pull the list away from what they are reading.
    private var addedUserScrolledSinceReposition = false
    /// Added's sources changed (a prompt's save) and the feed loads anew: its new window opens at the list's top, where
    /// the prompt the user just used is, rather than at the read mark.
    private var addedSourcesReloadOpensAtTop = false
    private var previousForYouCount = 0
    private var previousAddedCount = 0
    /// For you's refresh was running at its last update: a load-more waits for it (`ForYouFeedContext`).
    private var forYouWasRefreshing = false

    private var selectedSegment = 0
    /// The tab a tap selected while its shutter runs: the tabs show it at once, the pages swap under the shutter.
    private var tappedSegment: Int?
    /// The tab saved last has been read (the account's `EngineFeedSettings.openAdded`, else the device's
    /// `NewsFeedSettings.selectedTab`; `restoreStoredTab`): News opens on it, and is not ready before it knows which.
    private var hasReadStoredTab = false
    /// The user picked a tab on this screen: neither the stored tab nor the server's moves it.
    private var userChoseTab = false
    private var storedTabDisposable: Disposable?
    /// `feed.getSettings`, asked once as News's held requests first go out: its tab may move News (`applyServerTab`).
    private var didRefreshSettings = false
    private let settingsRefreshDisposable = MetaDisposable()
    /// A link menu's Open in Browser / Open in App in progress (`ChatMessageFeedLinkMenu`).
    private let linkMenuDisposable = MetaDisposable()
    /// The server's tab answered before the stored one was read: applied right after it.
    private var pendingServerOpensAdded: Bool?
    private let tabSwitchGeneration = NewsGeneration()
    private var validLayout: (layout: ContainerViewLayout, navigationBarHeight: CGFloat)?
    private var listInsets = UIEdgeInsets()
    /// For you's "Post hidden" flow, for the screen's lifetime (spec §2). Added has none: its rows do not swipe.
    private let forYouFeedback = NewsPostFeedbackController()
    /// Likes and dislikes, sent one at a time in the order they were cast.
    private var voteQueue = NewsPostVoteQueue()
    /// For you's channel hides: when a channel's mark in the stored feed comes off (`NewsChannelHideRequests`).
    private var channelHides = NewsChannelHideRequests()
    private var skeletonRowLayoutCache: (width: CGFloat, theme: PresentationTheme, strings: PresentationStrings, typography: NewsFeedTypography, layout: NewsSkeletonModelRow)?
    private var foregroundDisposable: Disposable?
    private var willEnterForegroundObserver: NSObjectProtocol?
    var isScreenVisible = false
    /// News disappeared under a screen pushed over it (a channel opened from a post): coming back to it is a return, on
    /// which For you never swaps its rows for a fresh feed, only offers one (`newsForYouOpening`'s `mayReplace`). Used up
    /// at `didAppear`; leaving the tab ends a return that never came (`NewsPushReturn`).
    private var pushReturn = NewsPushReturn()
    /// A dislike's cut of For you's unseen tail was asked: the list's next update asks its bottom edge again, which
    /// CoreList reports only on entering it, and the cut may leave the list already at it.
    private var rechecksForYouEdgeAfterCut = false
    /// The pages whose feed's held requests went out (0 For you, 1 Added): a feed's the first time its page is shown
    /// (`releaseRequestsIfNeeded(page:)`).
    private var releasedPages = Set<Int>()
    private var didResumeEventReporting = false
    private var isInForeground = true
    /// Another screen is over News (the media viewer, the in-app browser): its reads end until it is back.
    private var isCovered = false
    /// A link's long-press menu is open over a post: reads stop meanwhile, as a chat's do (`canReadHistory`).
    private var isLinkMenuOpen = false
    /// Actions for `messages.reportFeedEvents`; the lists' reads are their own (`NewsFeedListView.readMetrics`).
    private let feedEvents: NewsFeedEvents
    /// The page News opens on has shown what it starts with: its stored posts, or the skeleton when nothing is stored
    /// (`NewsScreen.ready`). Latched: later passes never take it back.
    private let readyValue = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var isReady = false
    var ready: Signal<Bool, NoError> {
        return self.readyValue.get()
    }

    /// Compact rows or expanded posts: the header's switch (and the "…" menu's choice), kept across launches
    /// (`NewsFeedSettings`).
    private(set) var displayMode: NewsFeedDisplayMode = .compact
    /// The stored choice's reads and this screen's saves of it not yet completed (`setDisplayMode`).
    private var displayModeReports = NewsDisplayModeReports()
    /// The spoiler photos and videos revealed here, for the screen's lifetime: every list's rows read it.
    private let spoilerReveals = NewsSpoilerReveals()
    /// Pinching the feed switches the modes (`NewsFeedPinch`): the lists' container scales about its centre.
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private var pinchState = NewsFeedPinchState()
    /// The list whose open search the pinch folded under the top row while the list rested at its top. The fold was the
    /// pinch's, not the user's: once the pinch is over and the list rests, a search still within its fold opens again
    /// (`openSearchFoldedByPinch`).
    private weak var searchFoldedByPinch: NewsFeedListView?
    /// A tap of haptics with every switch between the feed's modes.
    private let modeHaptic = HapticFeedback()
    /// Posts whose Show more was tapped: their whole text rather than its first lines.
    private var expandedTextPosts = Set<AnyHashable>()
    /// For the expanded rows' bubble.
    private var accountPeer: EnginePeer?
    /// The expanded rows' gallery plays its videos by these, as a chat would (`NewsGalleryVideoPlayer`).
    private var mediaAutoplay: NewsMediaAutoplaySettings?
    private var settingsDisposable: Disposable?
    private var accountPeerDisposable: Disposable?
    private var mediaAutoplayDisposable: Disposable?

    private var searchDisplayController: SearchDisplayController?
    private var searchContentNode: NewsSearchContentNode?
    private var isSearchActive = false
    /// The header and the pills recorded onto the active feed's flights (`MotionBake`; the design:
    /// docs/superpowers/specs/2026-11-20-news-keyframe-scrolling-design.md).
    private var headerBake: MotionBake?
    /// The refresh drop recorded onto the same flights, on its own: its glass's shape, the sticker and its mask, read
    /// over the drop alone, and only for a flight that passes the top.
    private var dropBake: MotionBake?
    /// The list whose flight the recordings play: a recording of a list no longer active ends.
    private weak var recordedList: NewsFeedListView?
    /// The running flight was offered to the recordings with row 0 loaded (`newsHeaderRecordsOnTick`).
    private var flightTriedWithFirstRow = false

    var requestActivateSearch: (() -> Void)?
    var requestDeactivateSearch: (() -> Void)?
    /// A post row's context menu, lifting the row's content out of the list.
    var openPostMenu: ((NewsFeedPostComponent.View, ContextGesture, NewsPostMenu) -> Void)?
    var openAdMenu: ((NewsFeedAdActions.MenuSource, NewsAdMenu) -> Void)?
    /// The ads already reported as seen on this screen (`reportAdViews`).
    private var reportedAdViews = Set<Data>()

    /// VoiceOver: the header (the Compact / Expanded switch, For you / Added, Search) first, then the feed and the
    /// search results. The header view spans the whole screen from the top as the lists do, so the frame sort would
    /// keep subview order and read the feed first.
    override var accessibilityElements: [Any]? {
        get {
            guard var elements = super.accessibilityElements else {
                return nil
            }
            if let index = elements.firstIndex(where: { ($0 as AnyObject) === self.headerView }) {
                elements.insert(elements.remove(at: index), at: 0)
            }
            return elements
        } set(value) {
            super.accessibilityElements = value
        }
    }

    init(context: AccountContext, controller: NewsScreen) {
        self.context = context
        self.controller = controller
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.forYou = NewsForYouFeedBinding(context: context)
        self.added = NewsAddedFeedBinding(context: context)
        self.feedEvents = NewsFeedEvents(engine: context.engine)

        super.init()

        self.backgroundColor = self.presentationData.theme.list.plainBackgroundColor

        self.addSubnode(self.listsContainerNode)
        self.listsContainerNode.view.addSubview(self.forYouList)
        self.listsContainerNode.view.addSubview(self.addedList)
        self.forYouList.isHidden = self.selectedSegment != 0
        self.addedList.isHidden = self.selectedSegment != 1
        self.addedOverlayView.isHidden = self.addedList.isHidden
        self.forYouOverlayView.isHidden = self.forYouList.isHidden
        self.view.addSubview(self.edgeEffectView)
        self.view.addSubview(self.headerView)
        self.headerView.addPageOverlay(self.forYouOverlayView)
        self.headerView.addPageOverlay(self.addedOverlayView)
        self.headerView.activateSearch = { [weak self] in
            self?.requestActivateSearch?()
        }
        self.headerView.toggleDisplayMode = { [weak self] in
            self?.toggleDisplayMode()
        }
        // VoiceOver's actions on the switch: the tab bar item's menu, with no menu to close first.
        self.headerView.reloadFeed = { [weak self] in
            self?.reloadFeed()
        }
        self.headerView.markAllAsRead = { [weak self] in
            self?.markAllAsRead()
        }
        self.headerView.selectSegment = { [weak self] index in
            self?.selectSegment(index)
        }
        self.headerView.openSettings = { [weak self] in
            self?.openSettings()
        }

        self.forYouList.reduceMotion = self.presentationData.reduceMotion
        self.forYouList.accentColor = self.presentationData.theme.list.itemAccentColor

        self.forYouList.onEdgeReached = { [weak self] edge in
            if edge == .bottom {
                self?.forYou.loadMoreAtBottom()
            }
        }
        self.forYou.holdsLoadMore = { [weak self] in
            return self?.voteQueue.holdsLoadMore ?? false
        }
        self.forYouList.onWillBeginDragging = { [weak self] in
            self?.feedEvents.end()
        }
        self.forYouList.readMetrics = self.makeReadMetrics(list: self.forYouList)
        self.bindScrolling(of: self.forYouList)
        self.forYouList.onVisibleRowsChanged = { [weak self] in
            guard let self else {
                return
            }
            self.reportAdViews()
            self.scanForYouTranslations()
            self.noteForYouPinchHintSeen()
        }
        self.bindAddedList(self.addedList)

        self.refreshController.selectedPage = { [weak self] in
            return self?.selectedSegment ?? 0
        }
        self.refreshController.makeInput = { [weak self] page in
            return self?.refreshInput(page: page)
        }
        self.refreshController.onBegin = { [weak self] page in
            if page == 0 {
                // A pull brings the feed's head: the pill's offer is taken.
                self?.forYou.beginPullRefresh()
                self?.updateForYouPill(transition: .immediate)
            } else {
                self?.added.beginPullRefresh()
            }
        }
        self.refreshController.onHold = { [weak self] page, hold in
            (page == 0 ? self?.forYouList : self?.addedList)?.setRefreshHold(hold)
        }
        self.refreshController.onPose = { [weak self] _, pose in
            guard let self else {
                return
            }
            // A recorded flight's bounce draws its own idle drop.
            guard newsRefreshPoseIsWritten(isFlightRecorded: self.dropBake?.isBaked ?? false, refreshIsIdle: self.refreshController.isIdle) else {
                return
            }
            self.headerView.segmentNode.updateRefreshDrop(pose: pose, theme: self.presentationData.theme)
        }
        self.headerBake = self.makeHeaderBake()
        self.dropBake = self.makeDropBake()
        // A refresh ended: its feed may leave main-thread physics now (`newsFeedScrollsOnMainThread`).
        self.refreshController.onRefreshEnded = { [weak self] page in
            guard let self else {
                return
            }
            self.updateScrollsOnMainThread(page == 0 ? self.forYouList : self.addedList)
        }
        self.refreshController.onInsertRows = { [weak self] page, slides in
            self?.revealPullRefresh(page: page, slides: slides)
        }
        self.forYou.onPullRefreshEnded = { [weak self] outcome in
            self?.refreshController.fetchEnded(outcome)
        }
        self.added.onPullRefreshEnded = { [weak self] outcome in
            self?.refreshController.fetchEnded(outcome)
        }

        self.forYou.updated = { [weak self] insertsAbove in
            guard let self else {
                return
            }
            // Posts going in above what is on screen (an ad in a slot on screen) leave it put, as Added's newer posts do;
            // the default anchor keeps a list resting at its top there, which would scroll them in.
            self.forYouUpdated(transition: .immediate, anchorMode: insertsAbove ? .preserveVisibleContent : .automatic)
        }
        // A fresh feed replaces the rows from the top, under the skeleton, as Reload Feed's does.
        self.forYou.replacementBegan = { [weak self] in
            self?.forYouList.scroll(toIndex: 0, pointOffset: 0.0, transition: .immediate)
        }
        self.added.updated = { [weak self] windowReplaced in
            guard let self else {
                return
            }
            if windowReplaced {
                self.pendingAddedReposition = true
            }
            self.updateAddedList(transition: .immediate)
        }
        // Rows going in or out ride `NewsSpring.rows` and play their own appears, so the list adds no fade of its own.
        self.forYouFeedback.updated = { [weak self] rowsChanged in
            self?.updateForYouList(transition: rowsChanged ? NewsFeedListView.feedbackRowsTransition : .immediate, animatesInsertions: !rowsChanged)
        }
        self.forYouFeedback.currentPosts = { [weak self] in
            return self?.forYou.feedbackPosts ?? []
        }
        self.forYouFeedback.visiblePosts = { [weak self] in
            return self?.forYouList.visibleItemIdentities ?? []
        }
        self.forYouFeedback.vote = { [weak self] vote, messageId in
            guard let self else {
                return
            }
            // A dislike is marked as it is cast, even if it never reaches the server: a relaunch shows no "Post hidden"
            // panel, and the post must not come back as a post. Undo's like takes the mark back once the server took it
            // (`sendVote`), so the stored feed follows the server.
            if vote == .dislike {
                self.forYou.setPostDisliked(messageId: messageId, disliked: true)
            }
            self.castVote(vote, messageId: messageId)
        }
        self.forYouFeedback.channelHidden = { [weak self] channel in
            self?.hideChannelFromForYou(channel)
        }
        self.added.sources.updated = { [weak self] in
            guard let self else {
                return
            }
            // A prompt coming or going at the top of a list resting there shows there (the default anchor keeps the
            // list at its top); anywhere else what is on screen stays put.
            self.updateAddedList(transition: .immediate, anchorMode: self.restsAtTop(self.addedList) ? .automatic : .preserveVisibleContent)
        }
        self.added.sources.sourcesChanged = { [weak self] in
            // Added not shown yet loads its first window with the new sources anyway (the settings sheet's save).
            guard let self, self.releasedPages.contains(1) else {
                return
            }
            self.addedSourcesReloadOpensAtTop = true
            self.addedUserScrolledSinceReposition = false
            self.added.reloadForSources()
        }
        self.added.sources.saveFailed = { [weak self] in
            guard let self else {
                return
            }
            self.controller?.presentToast(.info(title: nil, text: self.presentationData.strings.Login_UnknownError, timeout: nil, customUndoText: nil))
        }
        self.forYou.translation.updated = { [weak self] in
            guard let self else {
                return
            }
            // As Added's prompt: a prompt coming or going while For you rests at its top shows there; anywhere else what
            // is on screen stays put while rows switch between their texts.
            self.updateForYouList(transition: .immediate, anchorMode: self.restsAtTop(self.forYouList) ? .automatic : .preserveVisibleContent)
        }
        self.forYou.pinchHint.updated = { [weak self] in
            guard let self else {
                return
            }
            // The hint coming or going, as the prompts: at the top of a list resting there the list stays at its top;
            // anywhere else what is on screen stays put.
            self.updateForYouList(transition: .immediate, anchorMode: self.restsAtTop(self.forYouList) ? .automatic : .preserveVisibleContent)
        }
        self.forYou.translation.saveFailed = { [weak self] in
            guard let self else {
                return
            }
            self.controller?.presentToast(.info(title: nil, text: self.presentationData.strings.Login_UnknownError, timeout: nil, customUndoText: nil))
        }
        self.forYou.translation.needsScan = { [weak self] in
            self?.scanForYouTranslations()
        }
        self.forYou.translation.openDoNotTranslate = { [weak self] selected, updated in
            self?.controller?.presentTranslationLanguagePicker(mode: .doNotTranslate(selected: selected, updated: updated))
        }

        self.foregroundDisposable = (context.sharedContext.applicationBindings.applicationInForeground
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] inForeground in
            guard let self else {
                return
            }
            self.isInForeground = inForeground
            self.updateReadMetricsState()
            if !inForeground {
                self.feedEvents.cover()
            } else {
                // Only while News is on screen; didAppear revalidates when the user comes back to it.
                if self.isScreenVisible {
                    self.openShownFeed(mayReplace: !self.isCovered)
                    self.feedEvents.uncover()
                }
            }
            self.updateForYouShown()
        })
        // Before the app's first frame back: For you away long enough shows the skeleton from that frame, not its old
        // posts for a moment (`prepareOpen`). Its request waits for the app to be active (`openShownFeed`).
        self.willEnterForegroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self, self.isScreenVisible, self.selectedSegment == 0, self.tappedSegment == nil else {
                return
            }
            self.forYou.prepareOpen(mayReplace: !self.isCovered)
        })

        self.settingsDisposable = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.newsFeedSettings])
        |> map { sharedData -> NewsFeedDisplayMode in
            return (sharedData.entries[ApplicationSpecificSharedDataKeys.newsFeedSettings]?.get(NewsFeedSettings.self) ?? .defaultSettings).displayMode
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] displayMode in
            guard let self else {
                return
            }
            // The stored choice is applied as it is read; a later change (another account's News) morphs the rows. A
            // value reported while this screen's own save is still out is an older choice of its own, not a change.
            switch self.displayModeReports.reported() {
            case .ignore:
                break
            case let .apply(animated):
                self.applyDisplayMode(displayMode, animated: animated)
            }
        })
        // The tab saved last, read once: the account's once the device has its settings, the device's until then. News
        // opens on it. Later changes of the cached settings (another session's) never move the tab.
        let deviceTab = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.newsFeedSettings])
        |> take(1)
        |> map { sharedData -> NewsFeedTab in
            return (sharedData.entries[ApplicationSpecificSharedDataKeys.newsFeedSettings]?.get(NewsFeedSettings.self) ?? .defaultSettings).selectedTab
        }
        self.storedTabDisposable = (combineLatest(context.engine.feed.settings() |> take(1), deviceTab)
        |> deliverOnMainQueue).start(next: { [weak self] accountSettings, deviceTab in
            self?.restoreStoredTab(newsStartPage(accountSettings: accountSettings, deviceOpensAdded: deviceTab == .added))
        })
        self.accountPeerDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, self.accountPeer != peer else {
                return
            }
            self.accountPeer = peer
            if self.displayMode == .expanded {
                self.updateLists(transition: .immediate)
            }
        })
        // A chat's network type: no network counts as Wi-Fi (`ChatHistoryListNode`).
        let networkType = context.account.networkType
        |> map { type -> MediaAutoDownloadNetworkType in
            switch type {
            case .none, .wifi:
                return .wifi
            case .cellular:
                return .cellular
            }
        }
        |> distinctUntilChanged
        self.mediaAutoplayDisposable = (combineLatest(context.sharedContext.automaticMediaDownloadSettings, networkType)
        |> map { settings, networkType -> NewsMediaAutoplaySettings in
            return NewsMediaAutoplaySettings(downloadSettings: settings, networkType: networkType)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.mediaAutoplay != value else {
                return
            }
            self.mediaAutoplay = value
            if self.displayMode == .expanded {
                self.updateLists(transition: .immediate)
            }
        })
    }

    deinit {
        self.foregroundDisposable?.dispose()
        if let willEnterForegroundObserver = self.willEnterForegroundObserver {
            NotificationCenter.default.removeObserver(willEnterForegroundObserver)
        }
        self.settingsDisposable?.dispose()
        self.storedTabDisposable?.dispose()
        self.settingsRefreshDisposable.dispose()
        self.linkMenuDisposable.dispose()
        self.accountPeerDisposable?.dispose()
        self.mediaAutoplayDisposable?.dispose()
    }

    // MARK: Display mode (the header's switch, the "…" menu's Compact / Expanded, the pinch)

    /// The rows morph between the two layouts on the spring a scroll to top runs, so the height changes and the moving
    /// avatars ride one motion.
    private static let displayModeTransition: CoreListTransition = .spring(duration: NewsMorphMotion.duration)

    func setDisplayMode(_ displayMode: NewsFeedDisplayMode) {
        self.applyDisplayMode(displayMode, animated: true)
        self.displayModeReports.saveStarted()
        let _ = (updateNewsFeedSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
            return settings.withUpdatedDisplayMode(displayMode)
        })
        |> deliverOnMainQueue).start(completed: { [weak self] in
            self?.displayModeReports.saveEnded()
        })
    }

    /// Whether the header's switch and the pinch may change the mode now: not while a tab's shutter swaps the pages,
    /// where the morph would play on the page on screen only and the other would switch at once. The menu's choice and
    /// the stored choice always apply.
    private var displayModeSwitchIsAvailable: Bool {
        return newsDisplayModeSwitchIsAvailable(isSearchActive: self.isSearchActive, isTabSwitching: self.tappedSegment != nil)
    }

    /// The header's switch: the other mode, morphing the rows at once (no menu to wait for).
    private func toggleDisplayMode() {
        guard self.displayModeSwitchIsAvailable else {
            return
        }
        self.setDisplayMode(self.displayMode == .compact ? .expanded : .compact)
    }

    private func applyDisplayMode(_ displayMode: NewsFeedDisplayMode, animated: Bool) {
        guard displayMode != self.displayMode else {
            return
        }
        self.displayMode = displayMode
        // The switch's arrows follow every change; only a change made now plays their animation, and not under Reduce
        // Motion, the app's or the system's.
        self.headerView.setDisplayMode(displayMode, animated: newsDisplayModeArrowsAnimate(isAnimated: animated, appReducesMotion: self.presentationData.reduceMotion, systemReducesMotion: UIAccessibility.isReduceMotionEnabled))
        guard animated else {
            self.closeSwipedRows(animated: false)
            self.updateLists(transition: .immediate)
            return
        }
        self.modeHaptic.impact(.medium)
        // An open row the switch morphs closes at once, its content springing back on the morph's spring, in one
        // commit with the passes below: the swipe control renders in explicit transactions of its own, and one of them
        // alone could show the closed row ahead of its morph (the menu's switch runs in a turn of its own).
        CATransaction.begin()
        defer {
            CATransaction.commit()
        }
        self.closeSwipedRowsForMorph()
        // Read before any pass. A list resting at its top stays there: its first row keeps its place and the rows below
        // grow or shrink downward (`.preserveVisibleContent`, whose witness is that row). Anywhere else the row through
        // the visible area's centre keeps its midpoint while every row changes height (`.preserveCentredContent`), and
        // CoreList keeps the list's ends: no gap opens above the first row or below the last.
        let forYouRestsAtTop = self.restsAtTop(self.forYouList)
        let addedRestsAtTop = self.restsAtTop(self.addedList)
        // Every row the switch carries across the screen morphs, not only the few loaded in both layouts: the rows a
        // taller layout pushes away stay loaded, the rows a shorter one pulls in are laid out first. A list kept at its
        // top changes height below its first row only, so its rows travel up to twice as far as around the centre.
        let shrinks = displayMode == .compact
        let activeRestsAtTop = self.activeList === self.forYouList ? forYouRestsAtTop : addedRestsAtTop
        self.activeList.prepareHeightChange(screens: shrinks || activeRestsAtTop ? 4.0 : 3.0, preloadsRows: shrinks, duration: NewsScreenNode.displayModeTransition.duration)
        // One pass per list: on the page on screen every row's position and height ride one spring; the page off
        // screen switches at once (its morph would be unseen work, and would hold its rows' touches for its length).
        let forYouTransition: CoreListTransition = self.activeList === self.forYouList ? NewsScreenNode.displayModeTransition : .immediate
        let addedTransition: CoreListTransition = self.activeList === self.addedList ? NewsScreenNode.displayModeTransition : .immediate
        self.updateForYouList(transition: forYouTransition, anchorMode: forYouRestsAtTop ? .preserveVisibleContent : .preserveCentredContent)
        self.updateAddedList(transition: addedTransition, anchorMode: addedRestsAtTop ? .preserveVisibleContent : .preserveCentredContent)
        if self.activeList === self.addedList {
            // A pass without a scroll target reports no programmatic scroll (`onProgrammaticScroll`): the read mark
            // and the pill read where the rows will rest.
            self.trackAddedReading(settled: true)
            self.updatePill(transition: .immediate, settled: true)
        }
    }

    /// Whether a switch of the feed's mode keeps `list` at its top (a switch never scrolls a feed resting at its top
    /// away from it, either way): it has no rows, or its first post rests under the open search, or under the tabs with
    /// the search folded.
    private func restsAtTop(_ list: NewsFeedListView) -> Bool {
        if list.items.isEmpty {
            return true
        }
        guard let offset = list.scrollOffset(settled: true).knownValue else {
            return false
        }
        return offset <= (self.headerView.geometry?.blockHeight ?? 0.0) + 0.5
    }

    private func toggleTextExpanded(_ identity: AnyHashable) {
        let expands = !self.expandedTextPosts.contains(identity)
        if expands {
            self.expandedTextPosts.insert(identity)
        } else {
            self.expandedTextPosts.remove(identity)
        }
        let transition = NewsScreenNode.displayModeTransition
        if self.isSearchActive, let searchContentNode = self.searchContentNode {
            // A search result's Show more: its list grows; the feeds under the search take the change at once.
            searchContentNode.textExpansionChanged(identity: identity, expands: expands, transition: transition)
            self.updateLists(transition: .immediate)
            return
        }
        // The post grows by its hidden lines, on screen only: the rows under it stay loaded and slide down instead of
        // leaving in the pass's first frame (a pass that only reconfigures rows carries nothing out of CoreList's
        // window), as far as the screen's bottom (`NewsFeedListView.prepareTextExpansion`).
        let list = self.activeList
        if expands {
            list.prepareTextExpansion(identity: identity, duration: transition.duration)
        }
        // Only the list on screen animates.
        self.updateForYouList(transition: list === self.forYouList ? transition : .immediate)
        self.updateAddedList(transition: list === self.addedList ? transition : .immediate)
    }

    private func expandedContent(message: EngineMessage, identity: AnyHashable, analytics: NewsListAnalytics, list: NewsFeedListView) -> NewsFeedPostExpandedContent {
        let postId = message.id
        // A sponsored post is no feed post: its Show more, links and media report no feed events (its id is no post's).
        let reportsEvents = message.adAttribute == nil
        // Chats opened from For you's posts offer Add to News in their channel bar (`opensFromNewsForYou`).
        let fromForYou = analytics.surface == .feed
        return NewsFeedPostExpandedContent(
            presentationData: self.presentationData,
            accountPeer: self.accountPeer,
            isTextExpanded: self.expandedTextPosts.contains(identity),
            toggleTextExpanded: { [weak self] in
                guard let self else {
                    return
                }
                if reportsEvents && !self.expandedTextPosts.contains(identity) {
                    self.feedEvents.report(self.feedAction(.expand, messageId: postId, analytics: analytics))
                }
                self.toggleTextExpanded(identity)
            },
            openUrl: { [weak self] url in
                guard let self else {
                    return
                }
                self.openUrl(url, fromForYou: fromForYou, resolved: { [weak self] action in
                    guard let self, reportsEvents else {
                        return
                    }
                    let feedAction = self.feedAction(action, messageId: postId, analytics: analytics)
                    self.beginTimed(feedAction)
                })
            },
            openMedia: { [weak self] message, _, transition in
                guard let self else {
                    return false
                }
                // A sponsored post's picture opens its link, as the chat's does (a media click).
                if let attribute = message.adAttribute {
                    self.openAdLink(attribute, media: true, fromForYou: fromForYou)
                    return true
                }
                guard self.openMedia(message: message, transition: transition) else {
                    return false
                }
                if reportsEvents, let kind = newsOpenMediaKind(message) {
                    self.beginTimed(self.feedAction(.openMedia(kind), messageId: postId, analytics: analytics))
                }
                return true
            },
            openPeer: { [weak self] peer in
                guard let self else {
                    return
                }
                // A forward's header: a source channel's is open_channel of the source, its post when known, with the
                // list's surface and no slate; another source's, nothing. Any other peer is a mention, an in-app link
                // (reads.md §5).
                if !reportsEvents {
                    // A sponsored post's peer: nothing reported.
                } else if let forwardInfo = message.forwardInfo, (forwardInfo.source ?? forwardInfo.author)?.id == peer.id {
                    if case let .channel(channel) = peer, case .broadcast = channel.info {
                        self.context.engine.feed.reportEvent(peerId: peer.id, messageId: forwardInfo.sourceMessageId?.id ?? 0, action: .openChannel, surface: analytics.surface, via: postId)
                    }
                } else {
                    self.beginTimed(self.feedAction(.openLink(.inApp), messageId: postId, analytics: analytics))
                }
                self.openPeer(peer, fromForYou: fromForYou)
            },
            openInstantPage: { [weak self] message in
                guard let self else {
                    return
                }
                if reportsEvents {
                    self.beginTimed(self.feedAction(.openInstantView, messageId: postId, analytics: analytics))
                }
                self.openInstantPage(message: message)
            },
            openMessage: { [weak self] messageId in
                self?.openPost(messageId: messageId, fromForYou: fromForYou)
            },
            // A sponsored post's picture opens its link: it does not play.
            mediaAutoplay: reportsEvents ? self.mediaAutoplay : nil,
            // A long press on a link, a mention, a hashtag or a phone number: the chat's menu for it, a link's Open as
            // `openUrl` above, a mention's as `openPeer`, the lifted entity and the menu kept inside the list's viewport.
            linkMenu: ChatMessageFeedLinkMenu(controller: { [weak self] in
                return self?.controller
            }, contentAreaInScreenSpace: { [weak list] in
                guard let list, list.window != nil else {
                    return nil
                }
                return list.convert(list.viewport, to: nil)
            }, present: { [weak self] c, _ in
                // Over the window, the Copy toast too: the screen has no presentation context of its own, so the chat's
                // `.current` would show nothing (News's toasts are the window's, `NewsScreen.presentToast`). As
                // `openUrl`'s, the confirmation covers News and the toast does not.
                c.acceptsFocusWhenInOverlay = !(c is UndoOverlayController)
                self?.controller?.present(c, in: .window(.root))
            }, willOpenResolved: { [weak self] resolved in
                guard let self, reportsEvents else {
                    return
                }
                self.beginTimed(self.feedAction(newsFeedLinkAction(resolved), messageId: postId, analytics: analytics))
            }, openResolved: { [weak self] resolved, forceExternal in
                self?.openResolved(resolved, fromForYou: fromForYou, forceExternal: forceExternal)
            }, isOpenUpdated: { [weak self] isOpen in
                guard let self, self.isLinkMenuOpen != isOpen else {
                    return
                }
                self.isLinkMenuOpen = isOpen
                self.updateReadMetricsState()
            }, navigationActionDisposable: self.linkMenuDisposable)
        )
    }

    /// A post by its id (a reply header's target): opened in its chat once the chat's peer is known.
    private func openPost(messageId: EngineMessage.Id, fromForYou: Bool) {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.openPost(peer: peer, messageId: messageId, visit: nil, fromForYou: fromForYou)
        })
    }

    /// `resolved` learns, before the link opens, its action: `open_iv` for a page with Instant View (telegra.ph),
    /// otherwise `open_link` that leaves Telegram (`external`) or opens inside it (`in_app`). What it presents over News covers it (reads.md §3, a sheet: an invite, a sticker pack, an
    /// alert), a toast does not.
    private func openUrl(_ url: String, fromForYou: Bool = false, resolved reportResolved: ((EngineFeedAction) -> Void)? = nil) {
        guard self.controller != nil else {
            return
        }
        let context = self.context
        let _ = (context.sharedContext.resolveUrl(context: context, peerId: nil, url: url, skipUrlAuth: true)
        |> deliverOnMainQueue).start(next: { [weak self] resolved in
            guard let self, self.controller != nil else {
                return
            }
            reportResolved?(newsFeedLinkAction(resolved))
            self.openResolved(resolved, fromForYou: fromForYou, forceExternal: false)
        })
    }

    /// A link resolved: opened over News (`openUrl`, a link menu's Open in Browser / Open in App).
    private func openResolved(_ resolved: ResolvedUrl, fromForYou: Bool, forceExternal: Bool) {
        guard let controller = self.controller else {
            return
        }
        let context = self.context
        let navigationController = controller.navigationController as? NavigationController
        context.sharedContext.openResolvedUrl(resolved, context: context, urlContext: .generic, navigationController: navigationController, forceExternal: forceExternal, forceUpdate: false, openPeer: { [weak self] peer, _ in
            self?.openPeer(peer, fromForYou: fromForYou)
        }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: nil, present: { [weak controller] c, a in
            c.acceptsFocusWhenInOverlay = !(c is UndoOverlayController)
            controller?.present(c, in: .window(.root), with: a)
        }, dismissInput: {
        }, contentContext: nil, progress: nil, completion: nil)
    }

    private func openPeer(_ peer: EnginePeer, fromForYou: Bool = false) {
        guard let navigationController = self.controller?.navigationController as? NavigationController else {
            return
        }
        self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), opensFromNewsForYou: fromForYou))
    }

    /// A photo of the gallery, or media the bubble shows: the media viewer, as a tap in the chat opens it, zooming
    /// out of the row's photo (`transition`) and back into it.
    private func openMedia(message: EngineMessage, transition: NewsGalleryTransition?) -> Bool {
        guard let controller = self.controller, let navigationController = controller.navigationController as? NavigationController else {
            return false
        }
        // A video playing in place opens as the chat's does: the viewer takes its player over (`fromPlayingVideo`).
        return self.context.sharedContext.openChatMessage(OpenChatMessageParams(context: self.context, chatLocation: .peer(id: message.id.peerId), chatFilterTag: nil, chatLocationContextHolder: nil, message: message._asMessage(), standalone: false, reverseMessageGalleryOrder: false, mode: transition?.playsInPlace == true ? .automaticPlayback : .default, navigationController: navigationController, dismissInput: {
        }, present: { [weak controller] c, a, _ in
            controller?.present(c, in: .window(.root), with: a)
        }, transitionNode: { _, _, _ in
            return transition.map { ($0.node, $0.bounds, $0.snapshot) }
        }, addToTransitionSurface: { [weak self] view in
            self?.view.addSubview(view)
        }, openUrl: { [weak self] url in
            self?.openUrl(url)
        }, openPeer: { [weak self] peer, _ in
            self?.openPeer(EnginePeer(peer))
        }, callPeer: { _, _ in
        }, openConferenceCall: { _ in
        }, enqueueMessage: { _ in
        }, sendSticker: nil, sendEmoji: nil, setupTemporaryHiddenMedia: { _, _, _ in
        }, chatAvatarHiddenMedia: { _, _ in
        }))
    }

    /// Forward: the share sheet with the post's messages, as the media viewer forwards. `shared` learns of a copied link
    /// or a share outside Telegram (`messages.reportFeedEvents`'s `forward`); a forward to a chat the server sees itself.
    private func forward(messages: [EngineMessage], shared: @escaping (EngineFeedForwardKind) -> Void) {
        guard let controller = self.controller else {
            return
        }
        let shareScreen = self.context.sharedContext.makeShareScreen(context: self.context, params: ShareControllerParams(subject: .messages(messages.map { $0._asMessage() }), showInChat: nil, externalShare: true, onMediaTimestampLinkCopied: { _ in
            shared(.copyLink)
        }, externalShareStarted: {
            shared(.external)
        }))
        // A sheet covers News (reads.md §3): taking the focus, it ends News' reads until it closes (`setCovered`).
        shareScreen.acceptsFocusWhenInOverlay = true
        controller.present(shareScreen, in: .window(.root))
    }

    private func openInstantPage(message: EngineMessage) {
        guard let navigationController = self.controller?.navigationController as? NavigationController, let pageController = self.context.sharedContext.makeInstantPageController(context: self.context, message: message, sourcePeerType: nil) else {
            return
        }
        navigationController.pushViewController(pageController)
    }

    override func didLoad() {
        super.didLoad()

        // Pinching the feed switches Compact and Expanded. The tab bar's swipe between tabs takes one touch, so the two
        // never meet.
        let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.pinchGesture(_:)))
        pinchRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        self.listsContainerNode.view.addGestureRecognizer(pinchRecognizer)
        self.pinchRecognizer = pinchRecognizer
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.pinchRecognizer {
            return self.displayModeSwitchIsAvailable
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // The pinch rides the list's scroll, as a pinch on Photos' grid does, never the tab bar's swipe between tabs.
        if gestureRecognizer === self.pinchRecognizer {
            return !(otherGestureRecognizer is InteractiveTransitionGestureRecognizer)
        }
        return false
    }

    // The lists' scrolling waits for the swipe to fail, as it waits for the navigation back swipe. Not for the pinch:
    // a single finger would then scroll only once the pinch gave up on a second one.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.pinchRecognizer || otherGestureRecognizer is InteractiveTransitionGestureRecognizer {
            return false
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
    }

    // MARK: The tab bar's swipe between tabs

    /// What the lists leave to the tab bar's swipe between tabs, for a touch at `point` in this node: both ways, on
    /// either feed (no swipe pages between For you and Added since 2026-11-27: the tabs switch them), so News swipes to
    /// Chats and back as the chat list's own pages do. Only on the lists, not on the header over them; not with the
    /// search open, during a tab's shutter or a pinch. Content with horizontal drags of its own keeps them: a gallery
    /// that scrolls sideways, a message widget's slider, a playing round video. A swipe from a For you row's edge zones
    /// stays the row's (Interesting, Not Interested), measured in the row as the row measures them
    /// (`newsRowRevealAllowed`): the tab bar's recognizer leaves zones of the same width, but from the screen's edges, and
    /// the rows end at the list's side safe insets, so in landscape the two differ.
    func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        guard !self.isSearchActive, self.tappedSegment == nil, !self.isPinching else {
            return []
        }
        guard let hitView = self.view.hitTest(point, with: nil), hitView.isDescendant(of: self.listsContainerNode.view) else {
            return []
        }
        let activeList = self.activeList
        let pointInList = activeList.convert(point, from: self.view)
        if activeList.hasHorizontalScrollingRow(at: pointInList) {
            return []
        }
        if self.selectedSegment == 0, activeList.hasSwipeableRow(at: pointInList), newsRowRevealAllowed(touchX: pointInList.x - activeList.insets.left, width: activeList.bounds.width - activeList.insets.left - activeList.insets.right) {
            return []
        }
        // The post rows clear the reveal control's flag (`NewsPostRevealView`), so what still sets it is content of
        // their own.
        var current: UIView? = hitView
        while let view = current, view !== self.listsContainerNode.view {
            if view.disablesInteractiveTransitionGestureRecognizer {
                return []
            }
            if let test = view.interactiveTransitionGestureRecognizerTest, test(self.view.convert(point, to: view)) {
                return []
            }
            current = view.superview
        }
        return [.leftCenter, .rightCenter]
    }

    // MARK: Pinch (Compact ↔ Expanded)

    @objc private func pinchGesture(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            self.refreshController.detach()
            self.closeSwipedRows(animated: true)
            // A finger resting on a row while the other lands is a long press until here: the pinch has it now.
            self.activeList.cancelContextGestures()
            self.pinchState = NewsFeedPinchState()
            self.modeHaptic.prepareImpact(.medium)
            // The search block folds under the top row first, so the scaled feed does not pass through it. A list that
            // rested at its top with the search open gets it back once the pinch is over.
            self.searchFoldedByPinch = nil
            if let geometry = self.headerView.geometry, self.headerView.blockOffset < geometry.blockHeight {
                if let offset = self.activeList.scrollOffset(settled: true).knownValue, offset <= 0.5 {
                    self.searchFoldedByPinch = self.activeList
                }
                self.activeList.scroll(toIndex: 0, pointOffset: -geometry.blockHeight, transition: CoreListTransition(animation: .curve(duration: 0.3, curve: .easeInOut)))
            }
            self.setFeedScale(newsFeedPinchScale(progress: newsFeedPinchProgress(ratio: recognizer.scale)), transition: .immediate)
        case .changed:
            let progress = newsFeedPinchProgress(ratio: recognizer.scale)
            self.setFeedScale(newsFeedPinchScale(progress: progress), transition: .immediate)
            if self.pinchState.update(progress: progress) {
                // Out expands, in compacts, as Photos zooms its grid; toward the mode on screen the feed only gives.
                // The rows morph while the feed is still held scaled: the switch is seen where the fingers are.
                let displayMode: NewsFeedDisplayMode = progress > 0.0 ? .expanded : .compact
                if displayMode != self.displayMode {
                    // The pinch hint is gone for good once a pinch switched the mode (the header's switch and the menu
                    // do not count): its row leaves in this switch's morph pass.
                    self.forYou.pinchHint.pinched()
                    self.setDisplayMode(displayMode)
                }
            }
        case .ended, .cancelled, .failed:
            self.setFeedScale(1.0, transition: .animated(duration: 0.5, curve: .spring))
            self.openSearchFoldedByPinch()
        default:
            break
        }
    }

    private var isPinching: Bool {
        switch self.pinchRecognizer?.state {
        case .began?, .changed?:
            return true
        default:
            return false
        }
    }

    /// Opens a search the pinch folded once the pinch is over and the list rests: no finger on it (the list's pan rides
    /// the pinch and can outlive it) and no momentum, or `onScrollingEnded` asks again when they end. A list still
    /// within the fold goes back to its top on the 0.5 s spring, as a scroll to top does, and the header unfolds with
    /// it; one the user scrolled on past the fold keeps its place. Returns whether it scrolled.
    @discardableResult
    private func openSearchFoldedByPinch() -> Bool {
        guard let list = self.searchFoldedByPinch, !self.isPinching, !list.isDragging, !list.coreList.isScrollDecelerating else {
            return false
        }
        self.searchFoldedByPinch = nil
        guard list === self.activeList, !self.isSearchActive, let geometry = self.headerView.geometry, let offset = list.scrollOffset(settled: true).knownValue, offset > 0.5, offset <= geometry.blockHeight + 0.5 else {
            return false
        }
        list.scrollToTop()
        return true
    }

    /// Scales the lists' container about its centre (a sublayer transform is applied about the layer's anchor point),
    /// so the feed shrinks evenly from every edge.
    private func setFeedScale(_ scale: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateSublayerTransformScale(node: self.listsContainerNode, scale: scale, beginWithCurrentState: true)
    }

    private var activeList: NewsFeedListView {
        return self.selectedSegment == 0 ? self.forYouList : self.addedList
    }

    func updatePresentationData(_ presentationData: PresentationData) {
        self.presentationData = presentationData
        self.forYouList.reduceMotion = presentationData.reduceMotion
        self.addedList.reduceMotion = presentationData.reduceMotion
        self.forYouList.accentColor = presentationData.theme.list.itemAccentColor
        self.addedList.accentColor = presentationData.theme.list.itemAccentColor
        self.backgroundColor = presentationData.theme.list.plainBackgroundColor
        // An open search's results too (its theme, its text size).
        self.searchDisplayController?.updatePresentationData(presentationData)
        if let (layout, navigationBarHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
        }
    }

    /// Loaded before it is shown (the tab bar preloads News beside the selected tab), News sent nothing so far: its
    /// feeds held their requests. **Only the feed shown asks the server** (the user, 2026-12-03): a feed's requests
    /// (its page, its ads, For you's interests) go out the first time its page is shown (News appearing on it, a tap on
    /// its tab) or the user acts on it from the tab's menu (Mark All as Read is Added's, Reload Feed the page shown's),
    /// which does not count as opening it. The other feed shows what it has stored until its tab is tapped.
    private func releaseRequestsIfNeeded(page: Int) {
        guard !self.releasedPages.contains(page) else {
            return
        }
        self.releasedPages.insert(page)
        if !self.didRefreshSettings {
            self.didRefreshSettings = true
            // The account's settings with News's first requests: another device's tab may move News.
            self.settingsRefreshDisposable.set((self.context.engine.feed.refreshSettings()
            |> deliverOnMainQueue).start(next: { [weak self] settings in
                self?.applyServerTab(opensAdded: settings.openAdded)
            }))
        }
        if page == 0 {
            self.forYou.releaseRequests()
        } else {
            self.added.releaseRequests()
        }
        if !self.didResumeEventReporting {
            self.didResumeEventReporting = true
            // Events a previous run left in the reporter's outbox go out now, not with the next action.
            self.context.engine.feed.resumeEventReporting()
        }
    }

    /// The page shown asks its server as News opens (it appears, the app comes back to the foreground with it on
    /// screen): For you opens by the time it was away (`newsForYouOpening`: as it was, with the New posts pill, or a
    /// fresh feed when `mayReplace`), Added revalidates. The other page asks when its tab is tapped
    /// (`setSelectedSegment`).
    private func openShownFeed(mayReplace: Bool = true) {
        let page = self.selectedSegment
        self.releaseRequestsIfNeeded(page: page)
        if page == 1 {
            self.added.feed.revalidate()
        } else {
            self.forYou.open(mayReplace: mayReplace)
        }
    }

    /// News entered the window (`isInHierarchy`, set before this is called): the tab bar shows it (a tap, at once when it
    /// was preloaded) or brings it in beside the selected tab (a swipe). A page whose stored posts are not read yet shows
    /// its skeleton from this frame on, not nothing (`NewsListSkeletonFloor`); read before, they show as they are.
    override func didEnterHierarchy() {
        super.didEnterHierarchy()
        // For you away long enough gives way to the skeleton before this frame; nothing is sent until it is shown
        // (`didAppear`): a swipe may only peek at News. A return from a screen pushed over News only offers a fresh feed.
        if self.selectedSegment == 0, self.tappedSegment == nil {
            self.forYou.prepareOpen(mayReplace: self.pushReturn.mayReplace)
        }
        if !self.forYouSkeletonFloor.hasDecidedFirstContent {
            self.updateForYouList(transition: .immediate)
        }
        if !self.addedSkeletonFloor.hasDecidedFirstContent {
            self.updateAddedList(transition: .immediate)
        }
    }

    func didAppear() {
        self.isScreenVisible = true
        self.refreshController.isScreenVisible = true
        self.openShownFeed(mayReplace: self.pushReturn.appeared())
        self.updateForYouShown()
        self.updateReadMetricsState()
        self.feedEvents.uncover()
    }

    /// `pushedOver`: a screen was pushed over News (`pushReturn`), rather than another tab selected.
    func didDisappear(pushedOver: Bool) {
        self.isScreenVisible = false
        self.pushReturn.disappeared(pushedOver: pushedOver)
        self.refreshController.isScreenVisible = false
        self.updateForYouShown()
        self.updateReadMetricsState()
        self.feedEvents.cover()
    }

    /// For you is shown while News is on screen on its page with the app in the foreground; a viewer, the in-app
    /// browser or the search over it leave it shown. When it stops is the next open's time away.
    private func updateForYouShown() {
        self.forYou.noteShown(self.isScreenVisible && self.isInForeground && self.selectedSegment == 0)
    }

    /// The tab bar's scroll to top, and a tap on the selected tab.
    func scrollToTop() {
        if self.selectedSegment == 1 {
            self.goToTopOfAdded()
        } else {
            self.activeList.scrollToTop()
        }
    }

    /// Added's way to its top is the New posts pill's: a scroll when the newest post is loaded, otherwise a jump to
    /// the newest page.
    private func goToTopOfAdded() {
        if self.added.jump != nil || self.added.beginJump() {
            return
        }
        self.addedList.scrollToTop()
    }

    func markAllAsRead() {
        self.releaseRequestsIfNeeded(page: 1)
        self.added.feed.markAllRead()
    }

    /// The current page reloads under its skeleton, from the top.
    func reloadFeed() {
        self.releaseRequestsIfNeeded(page: self.selectedSegment)
        self.activeList.scroll(toIndex: 0, pointOffset: 0.0, transition: .immediate)
        if self.selectedSegment == 0 {
            self.forYou.reloadFeed()
        } else {
            // The reload is the user's own request: its window opens at the read mark however the list was
            // scrolled before.
            self.addedUserScrolledSinceReposition = false
            self.addedSourcesReloadOpensAtTop = false
            self.added.reloadFeed()
        }
    }

    private func selectSegment(_ index: Int) {
        let displayed = self.tappedSegment ?? self.selectedSegment
        guard index != displayed else {
            if self.tappedSegment == nil {
                // As tapping the current Peer Info tab does.
                self.scrollToTop()
            }
            return
        }
        guard let (layout, navigationBarHeight) = self.validLayout else {
            return
        }
        self.userChoseTab = true
        self.refreshController.detach()
        // Feed2 FeedStore.swift:799-815: the shutter fades in, the pages swap while it is opaque, and it fades out.
        let token = self.tabSwitchGeneration.begin()
        self.tappedSegment = index
        self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .animated(duration: 0.4, curve: .spring))

        let shutter = self.headerView.shutterView
        let fromAlpha = CGFloat(shutter.layer.presentation()?.opacity ?? Float(shutter.alpha))
        shutter.layer.removeAnimation(forKey: "opacity")
        shutter.alpha = 1.0
        shutter.layer.animateAlpha(from: fromAlpha, to: 1.0, duration: NewsShutter.fadeInDuration, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)

        Queue.mainQueue().after(NewsShutter.swapDelay, { [weak self] in
            guard let self, self.tabSwitchGeneration.isCurrent(token) else {
                return
            }
            self.tappedSegment = nil
            self.setSelectedSegment(index, transition: .immediate)
        })
        Queue.mainQueue().after(NewsShutter.fadeOutDelay, { [weak self] in
            guard let self, self.tabSwitchGeneration.isCurrent(token) else {
                return
            }
            let shutter = self.headerView.shutterView
            shutter.alpha = 0.0
            shutter.layer.animateAlpha(from: 1.0, to: 0.0, duration: NewsShutter.fadeOutDuration, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue)
        })
    }

    /// A tap on a tab, the user's own: the page shows, its feed revalidates as on opening, and News opens on it next time
    /// (`saveSelectedTab`). Nothing else comes here: the stored tab's and the server's restore, paging, search and
    /// refreshes never save a tab.
    private func setSelectedSegment(_ index: Int, transition: ContainedViewLayoutTransition) {
        self.userChoseTab = true
        let changed = index != self.selectedSegment
        if index == 0 {
            // Its first frame shows the skeleton when For you was away long enough.
            self.forYou.prepareOpen(mayReplace: true)
        }
        self.showSegment(index, transition: transition)
        // Its feed's first requests, when this is the first time it is shown.
        self.releaseRequestsIfNeeded(page: index)
        // After the layout: revalidating can push the feed's state synchronously, and the Added list's update then
        // moves the header to its fold at once, leaving the animated layout nothing to animate.
        if index == 1 {
            self.added.feed.revalidate()
        } else {
            self.forYou.open(mayReplace: true)
        }
        self.segmentShown()
        if changed {
            self.saveSelectedTab(index)
        }
    }

    /// The user's pick, for the account (`feed.setSelectedTab`, the notes: on an explicit choice only) and for this
    /// device, whose setting stands in until the device has the account's settings.
    private func saveSelectedTab(_ index: Int) {
        let tab: NewsFeedTab = index == 1 ? .added : .forYou
        let _ = updateNewsFeedSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { settings in
            return settings.withUpdatedSelectedTab(tab)
        }).startStandalone()
        // A settings answer from before the pick would store the old tab after this one's.
        self.settingsRefreshDisposable.set(nil)
        let _ = self.context.engine.feed.setSelectedTab(openAdded: index == 1).startStandalone()
    }

    /// News opens on the tab saved last (`newsStartPage`), read once as the screen starts: at once, before it is ready
    /// (`updateReady` waits for it), so the other feed never shows first, and only that feed asks the server
    /// (`openShownFeed`). A tab the user picked meanwhile stands.
    private func restoreStoredTab(_ index: Int) {
        self.hasReadStoredTab = true
        self.restoreTab(index)
        if let opensAdded = self.pendingServerOpensAdded {
            self.pendingServerOpensAdded = nil
            self.applyServerTab(opensAdded: opensAdded)
        }
        self.updateReady()
    }

    /// The server's saved tab (`feed.getSettings`, asked as News's first requests go out): picked on another device, it
    /// moves News there while the user has not picked one here (`newsServerTabPage`). Never saved back.
    private func applyServerTab(opensAdded: Bool) {
        guard self.hasReadStoredTab else {
            self.pendingServerOpensAdded = opensAdded
            return
        }
        if let index = newsServerTabPage(serverOpensAdded: opensAdded, shownPage: self.selectedSegment, userChoseTab: self.userChoseTab, isTabSwitching: self.tappedSegment != nil, isSearchActive: self.isSearchActive) {
            // A tab switch, as a tap's: a pull under way stays with the page it began on.
            self.refreshController.detach()
            self.restoreTab(index)
        }
    }

    /// A stored or the server's tab shown: the restore's path, which saves nothing.
    private func restoreTab(_ index: Int) {
        if !self.userChoseTab, self.tappedSegment == nil, index != self.selectedSegment {
            self.showSegment(index, transition: .immediate)
            if self.validLayout == nil {
                // Laid out later: only the page shown is unhidden there.
                self.forYouList.isHidden = index != 0
                self.addedList.isHidden = index != 1
                self.addedOverlayView.isHidden = self.addedList.isHidden
                self.forYouOverlayView.isHidden = self.forYouList.isHidden
            }
            self.segmentShown()
            // Shown after News appeared (the server's tab, or a stored one read late): the page now shown asks its
            // server.
            if self.isScreenVisible {
                self.openShownFeed()
            }
        }
    }

    /// The page `index` shows, laid out with `transition`.
    private func showSegment(_ index: Int, transition: ContainedViewLayoutTransition) {
        self.closeSwipedRows(animated: true)
        // A search the pinch folded on the page being left stays folded.
        self.searchFoldedByPinch = nil
        if index != self.selectedSegment {
            // The recording plays the page being left: it ends where that page is, and the layout below animates the
            // header from there.
            self.endHeaderRecording()
        }
        self.selectedSegment = index
        if let (layout, navigationBarHeight) = self.validLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: transition)
        }
        self.updateForYouShown()
    }

    /// What follows the page shown: its reading, its pill and its reads.
    private func segmentShown() {
        self.trackAddedReading()
        self.updateForYouPill(transition: .immediate)
        self.updateReadMetricsState()
    }

    /// The two lists side by side, the selected one on screen. The other one is hidden once nothing shows it.
    private func layoutPages(transition: ContainedViewLayoutTransition) {
        guard let (layout, _) = self.validLayout else {
            return
        }
        let pages: [[UIView]] = [[self.forYouList, self.forYouOverlayView], [self.addedList, self.addedOverlayView]]
        for (index, views) in pages.enumerated() {
            let frame = CGRect(origin: CGPoint(x: CGFloat(index - self.selectedSegment) * layout.size.width, y: 0.0), size: layout.size)
            for view in views {
                if view.bounds.size != frame.size {
                    // Only the position animates.
                    view.frame = CGRect(origin: view.frame.origin, size: frame.size)
                }
                if index == self.selectedSegment {
                    view.isHidden = false
                }
                transition.updateFrame(view: view, frame: frame, completion: { [weak self, weak view] _ in
                    guard let self, let view else {
                        return
                    }
                    if index != self.selectedSegment {
                        view.isHidden = true
                    }
                })
            }
        }
        // The page moved without a scroll: what of each list is on screen changed (its videos play only there).
        self.forYouList.updateMediaVisibility()
        self.addedList.updateMediaVisibility()
    }

    // MARK: Navigation

    /// A post of a list opened in its channel (the row's tap, Show in Chat): `open_post`, and a recommended post's
    /// channel opens as its visit, so the reads there carry the recommendation.
    private func openPostFromList(peer: EnginePeer, messageId: EngineMessage.Id, analytics: NewsListAnalytics, chatTranslation: NewsChatTranslation?) {
        let recommendation = analytics.recommendation(messageId)
        self.feedEvents.report(self.feedAction(.openPost, messageId: messageId, analytics: analytics))
        self.openPost(peer: peer, messageId: messageId, visit: recommendation.map { EngineFeedRecommendationVisit(peerId: peer.id, messageIds: [messageId], recommendation: $0) }, fromForYou: analytics.surface == .feed, translationVisit: self.chatTranslationVisit(chatTranslation, peerId: peer.id))
    }

    /// The translation a post's channel opens in (the user, 2026-12-17): For you's, as its row shows the post, for that
    /// visit only, with Premium and chat translation available (`newsChatTranslationVisit`).
    private func chatTranslationVisit(_ chatTranslation: NewsChatTranslation?, peerId: EnginePeer.Id) -> ChatTranslationVisit? {
        return newsChatTranslationVisit(chatTranslation, isPremium: self.context.isPremium, chatTranslationAvailable: canTranslateChats(context: self.context)).map {
            ChatTranslationVisit(peerId: peerId, fromLang: $0.fromLang, toLang: $0.toLang)
        }
    }

    private func openPost(peer: EnginePeer, messageId: EngineMessage.Id, visit: EngineFeedRecommendationVisit?, fromForYou: Bool, translationVisit: ChatTranslationVisit? = nil) {
        guard let navigationController = self.controller?.navigationController as? NavigationController else {
            return
        }
        // Back returns to a feed without an open swipe.
        self.closeSwipedRows(animated: false)
        // Back returns to the feed, so the back button shows no unread chats.
        self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: nil, timecode: nil, setupReply: false, cachedAnchor: true), showsUnreadChatsBackBadge: false, feedRecommendationVisit: visit, opensFromNewsForYou: fromForYou, translationVisit: translationVisit))
    }

    // MARK: Analytics (read metrics and `messages.reportFeedEvents`)

    /// A list's surface and the recommendations of its posts: For you's and the search's come from their answers,
    /// Added's posts have none. For you is `feed`, Added `added`, the search `search`.
    private func analytics(of list: NewsFeedListView) -> NewsListAnalytics {
        if list === self.forYouList {
            return NewsListAnalytics(surface: .feed, recommendation: { [weak self] messageId in
                return self?.forYou.recommendation(for: messageId)
            })
        } else if list === self.addedList {
            return NewsListAnalytics(surface: .added, recommendation: { _ in
                return nil
            })
        } else {
            return NewsListAnalytics(surface: .search, recommendation: { [weak self] messageId in
                return self?.searchContentNode?.recommendation(for: messageId)
            })
        }
    }

    private func makeReadMetrics(list: NewsFeedListView) -> NewsReadMetrics {
        let analytics = self.analytics(of: list)
        return NewsReadMetrics(engine: self.context.engine, surface: analytics.surface, recommendation: analytics.recommendation)
    }

    /// Reads count while News is on screen, uncovered, with the app in the foreground, in the list it shows: the
    /// search's while it is open, otherwise the selected page's. The other lists' posts have left the viewport.
    private func updateReadMetricsState() {
        let isActive = self.isScreenVisible && self.isInForeground && !self.isCovered && !self.isLinkMenuOpen
        defer {
            self.reportAdViews()
        }
        self.forYouList.readMetrics?.setState(isActive: isActive, isShown: !self.isSearchActive && self.selectedSegment == 0)
        self.addedList.readMetrics?.setState(isActive: isActive, isShown: !self.isSearchActive && self.selectedSegment == 1)
        self.searchContentNode?.setReadMetricsActive(isActive && self.isSearchActive)
        // The same moments make Added's page seen or not, and For you's pinch hint.
        self.noteAddedPromptSeen()
        self.noteForYouPinchHintSeen()
    }

    private func feedAction(_ action: EngineFeedAction, messageId: EngineMessage.Id, analytics: NewsListAnalytics) -> NewsFeedAction {
        return NewsFeedAction(peerId: messageId.peerId, messageId: messageId.id, action: action, surface: analytics.surface, attribution: newsFeedAttribution(analytics.recommendation(messageId)), eventTime: Int32(Date().timeIntervalSince1970))
    }

    /// An action timed until News is back (`NewsFeedEvents`): a screen presented synchronously has covered News already.
    private func beginTimed(_ action: NewsFeedAction) {
        self.feedEvents.beginTimed(action)
        if self.isCovered {
            self.feedEvents.cover()
        }
    }

    /// News is no longer the selected tab, perhaps with a viewer still over it: the timed action ends now, with the time
    /// so far if something covered News, rather than at the return to News or never.
    func leftTab() {
        self.feedEvents.end()
        // A screen pushed over News and popped while another tab was selected never returned to it: the next showing is
        // no return.
        self.pushReturn.leftTab()
        // The visit is over: a folders prompt seen on it does not show again, nor the translation's chips.
        self.added.sources.endVisit()
        self.forYou.translation.endVisit()
        // A visit the pinch hint counted is over: its third does not show again.
        self.forYou.pinchHint.endVisit()
    }

    /// For you's posts near the screen go to its translation (`NewsForYouFeedBinding.scanTranslations`).
    private func scanForYouTranslations() {
        self.forYou.scanTranslations(visibleIdentities: self.forYouList.visibleItemIdentities)
    }

    /// Added's page is what the user sees: News on screen, uncovered, in the foreground, on Added, no search over it.
    private var isAddedOnScreen: Bool {
        return self.isScreenVisible && self.isInForeground && !self.isCovered && !self.isSearchActive && self.selectedSegment == 1 && self.tappedSegment == nil
    }

    /// The folders prompt counts as shown (once per account) when its row is half on screen with Added shown, not when
    /// it is merely in the rows: Added is built beside For you, and opens at its read mark, often far below its top.
    private func noteAddedPromptSeen() {
        guard self.added.sources.prompts.prompt == .folders, self.isAddedOnScreen, self.addedList.halfVisibleItemIdentities.contains(NewsAddedSources.foldersIdentity) else {
            return
        }
        self.added.sources.foldersSeen()
    }

    /// For you's page is what the user sees: as `isAddedOnScreen`, on For you.
    private var isForYouOnScreen: Bool {
        return self.isScreenVisible && self.isInForeground && !self.isCovered && !self.isSearchActive && self.selectedSegment == 0 && self.tappedSegment == nil
    }

    /// The pinch hint counts a visit the first time on it that its row is half on screen with For you shown, as the
    /// folders prompt is seen (`NewsPinchHintState.seen`).
    private func noteForYouPinchHintSeen() {
        guard self.forYou.pinchHint.isShown, self.isForYouOnScreen, self.forYouList.halfVisibleItemIdentities.contains(NewsPinchHint.identity) else {
            return
        }
        self.forYou.pinchHint.seen()
    }

    /// "Don't show posts from ‹channel›": hidden from For you on the server (`feed.setChannelHidden`); its posts already
    /// left the feed here (`NewsPostFeedbackController`) and stay gone for the screen's lifetime even if the call fails.
    /// No `hide_channel` event goes out for it (the server's notes).
    // MARK: Settings

    /// The header's settings key: the News Settings sheet, whose changes are saved as it closes.
    private func openSettings() {
        guard isNewsFeedEnabled(appConfiguration: self.context.currentAppConfiguration.with { $0 }, isPremium: self.context.isPremium) else {
            return
        }
        self.controller?.presentSettings(channelUnhidden: { [weak self] peerId in
            self?.forYouChannelUnhidden(peerId)
        }, save: { [weak self] changes, saved in
            self?.saveSettings(changes, saved: saved)
        })
    }

    /// The sheet's changes, each section by its own call (no call saves the sheet whole): the interests beside the others,
    /// the sources before the translation (each of those answers is stored whole, so one sent beside the other could land
    /// last with the other's old values). "Settings saved" only once every call went through; the generic error toast
    /// otherwise; nothing changed, no toast. Added reloads when its sources changed (`sourcesChanged`).
    private func saveSettings(_ changes: NewsSettingsChanges, saved: EngineFeedSettings?) {
        var expected = 0
        if changes.interests != nil {
            expected += 1
        }
        if changes.sources != nil {
            expected += 1
        }
        if changes.translation != nil {
            expected += 1
        }
        let run = NewsSettingsSaveRun(expected: expected, ended: { [weak self] outcome in
            guard let self else {
                return
            }
            let strings = self.presentationData.strings
            switch outcome {
            case .saved:
                self.controller?.presentToast(.info(title: nil, text: strings.News_Settings_Saved, timeout: nil, customUndoText: nil))
            case .failed:
                self.controller?.presentToast(.info(title: nil, text: strings.Login_UnknownError, timeout: nil, customUndoText: nil))
            }
        })
        if let interests = changes.interests {
            self.forYou.saveInterests(interests, completion: run.report)
        }
        // A choice saved from the sheet answers the feed's prompt that asks it.
        let engine = self.context.engine
        let translation = self.forYou.translation
        let saveTranslation: () -> Void = {
            if let change = changes.translation {
                translation.save(toLanguage: change.toLanguage, doNotTranslate: change.doNotTranslate, completion: { success in
                    if success {
                        let _ = ApplicationSpecificNotice.setNewsForYouTranslatePromptAnswered(engine: engine).startStandalone()
                    }
                    run.report(success)
                })
            }
        }
        if let sources = changes.sources {
            self.added.sources.save(sources, saved: saved, completion: { success in
                if success {
                    if sources.excludeArchive != saved?.excludeArchive {
                        let _ = ApplicationSpecificNotice.setNewsAddedArchivePromptAnswered(engine: engine).startStandalone()
                    }
                    if let filterIds = sources.filterIds, Set(filterIds) != Set(saved?.filterIds ?? []) {
                        let _ = ApplicationSpecificNotice.setNewsAddedFoldersPromptShown(engine: engine).startStandalone()
                    }
                }
                run.report(success)
                saveTranslation()
            })
        } else {
            saveTranslation()
        }
    }

    private func hideChannelFromForYou(_ peerId: EnginePeer.Id) {
        // Its posts leave the stored feed with the screen's rows, so a relaunch does not bring them back (the review of
        // 2026-12-17); refused, with no other hide of it out and none taken since its last Unhide, they go back there,
        // the server still sending them, while the screen keeps them hidden (`NewsChannelHideRequests`).
        self.forYou.setChannelPostsHidden(peerId: peerId, hidden: true)
        self.channelHides.asked(peerId)
        let _ = (self.context.engine.feed.setChannelHidden(peerId: peerId, hidden: true)
        |> deliverOnMainQueue).startStandalone(error: { [weak self] error in
            guard let self else {
                return
            }
            self.channelHideAnswered(peerId, taken: false)
            let strings = self.presentationData.strings
            let text: String
            switch error {
            case .hiddenChannelsLimit:
                text = strings.News_HideChannel_LimitReached
            case .generic:
                text = strings.Login_UnknownError
            }
            self.controller?.presentToast(.info(title: nil, text: text, timeout: nil, customUndoText: nil))
        }, completed: { [weak self] in
            self?.channelHideAnswered(peerId, taken: true)
        })
    }

    private func channelHideAnswered(_ peerId: EnginePeer.Id, taken: Bool) {
        if self.channelHides.answered(peerId, taken: taken) {
            self.forYou.setChannelPostsHidden(peerId: peerId, hidden: false)
        }
    }

    /// The settings sheet's Unhide was taken: the channel's posts are stored again, the server sending them, unless a
    /// hide of it is out, whose answer decides (`NewsChannelHideRequests.unhidden`); the screen keeps them hidden for its
    /// lifetime.
    private func forYouChannelUnhidden(_ peerId: EnginePeer.Id) {
        if self.channelHides.unhidden(peerId) {
            self.forYou.setChannelPostsHidden(peerId: peerId, hidden: false)
        }
    }

    /// Another screen came over News (the media viewer, the in-app browser) or went away: News' reads end while it is
    /// there, and the timed action's measure runs until it closes.
    func setCovered(_ isCovered: Bool) {
        guard self.isCovered != isCovered else {
            return
        }
        self.isCovered = isCovered
        self.updateReadMetricsState()
        if isCovered {
            self.feedEvents.cover()
        } else {
            self.feedEvents.uncover()
        }
    }

    // MARK: Lists

    /// A post row measured at the rows' width, for the skeletons; measured again when the width or the
    /// presentation changes.
    private func skeletonRowLayout() -> NewsSkeletonModelRow {
        let width = max(1.0, (self.validLayout?.layout.size.width ?? 0.0) - self.listInsets.left - self.listInsets.right)
        let presentationData = self.presentationData
        let typography = NewsFeedTypography(lists: presentationData)
        if let cache = self.skeletonRowLayoutCache, cache.width == width, cache.theme === presentationData.theme, cache.strings === presentationData.strings, cache.typography == typography {
            return cache.layout
        }
        let layout = newsFeedSkeletonRowLayout(context: self.context, theme: presentationData.theme, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, typography: typography, width: width)
        self.skeletonRowLayoutCache = (width, presentationData.theme, presentationData.strings, typography, layout)
        return layout
    }

    private func itemEnvironment(list: NewsFeedListView) -> NewsFeedItemEnvironment {
        // For you's rows swipe both ways (Interesting from the left, Not Interested from the right) and have the "Post
        // hidden" flow; Added's rows and search results do neither.
        let segment: Int? = list === self.forYouList ? 0 : (list === self.addedList ? 1 : nil)
        let analytics = self.analytics(of: list)
        let feedbackController: NewsPostFeedbackController? = segment == 0 ? self.forYouFeedback : nil
        var postSwipe: ((EnginePeer, EngineMessage.Id, AnyHashable) -> NewsPostSwipe)?
        var feedback: NewsFeedItemFeedback?
        if segment == 0 {
            postSwipe = { [weak self, weak list, weak feedbackController] _, messageId, post in
                return NewsPostSwipe(action: { action in
                    self?.postSwipeAction(action, messageId: messageId, post: post, feedback: feedbackController)
                }, opened: { row in
                    list?.closeSwipedRows(except: row, animated: true)
                }, separatorAlphaChanged: { _ in
                    list?.updateSwipeSeparators()
                })
            }
        }
        if let feedbackController {
            feedback = NewsFeedItemFeedback(state: feedbackController.state, postAppearTimes: feedbackController.postAppearTimes, panelAppearTimes: feedbackController.panelAppearTimes, undo: { [weak feedbackController] post, channel in
                feedbackController?.undo(post: post, channel: channel)
            }, choose: { [weak feedbackController] post, channel, choice in
                feedbackController?.choose(post: post, channel: channel, choice: choice)
            })
        }
        // A long press: For you's votes (the swipe's actions) and Share, over the post's preview: its chat at the post
        // for a compact row, the post on a card for an expanded one.
        // The card shows the post as its row does (translated or not); everything else takes its messages as stored.
        let postContextMenu: (NewsFeedPostComponent.View, ContextGesture, EnginePeer, [EngineMessage], NewsShownPost, AnyHashable) -> Void = { [weak self, weak feedbackController, weak list] row, gesture, peer, messages, shown, post in
            guard let self, let first = messages.first else {
                return
            }
            let preview: NewsPostMenu.Preview
            var cardRead: NewsPostCardRead?
            if self.displayMode == .expanded, let card = self.previewCard(peer: peer, messages: shown.messages, translationBadge: shown.translationBadge) {
                preview = .card(card)
                // The card is the post's read while the menu is open, in the list the row is in.
                cardRead = NewsPostCardRead(update: { [weak list] geometry in
                    list?.readMetrics?.setPreview(geometry.map { geometry in
                        NewsPreviewRead(messageId: first.id, contentHeight: geometry.contentHeight, cardHeight: geometry.cardHeight, scrollOffset: geometry.scrollOffset)
                    })
                }, userActivity: { [weak list] in
                    list?.readMetrics?.reportUserActivity()
                })
            } else {
                preview = .chat(peer: peer, messageId: first.id)
            }
            var translation: NewsPostMenu.Translation?
            if segment == 0, let state = self.forYou.translation.menuState(post: post, messages: messages) {
                var isTranslated = false
                if case .translated = state {
                    isTranslated = true
                }
                translation = NewsPostMenu.Translation(isTranslated: isTranslated, toggle: { [weak self] in
                    self?.forYou.translation.toggleOriginal(post: post)
                })
            }
            self.openPostMenu?(row, gesture, NewsPostMenu(preview: preview, hasFeedbackActions: segment == 0, isForYou: segment == 0, translationVisit: self.chatTranslationVisit(shown.chatTranslation, peerId: peer.id), interesting: { [weak self] in
                self?.castVote(.like, messageId: first.id)
            }, notInterested: { [weak feedbackController] in
                feedbackController?.notInterested(post: post, messageId: first.id)
            }, share: { [weak self] in
                guard let self else {
                    return
                }
                self.forward(messages: messages, shared: { [weak self] kind in
                    guard let self else {
                        return
                    }
                    self.feedEvents.report(self.feedAction(.forward(kind), messageId: first.id, analytics: analytics))
                })
            }, openedFromPreview: { [weak self] in
                guard let self else {
                    return
                }
                self.feedEvents.report(self.feedAction(.openPost, messageId: first.id, analytics: analytics))
            }, cardRead: cardRead, translation: translation))
        }
        // For you's posts as its translation shows them; Added's and search results' as stored.
        var translatePost: ((AnyHashable, [EngineMessage]) -> NewsShownPost?)?
        if segment == 0 {
            let translation = self.forYou.translation
            let strings = self.presentationData.strings
            translatePost = { [weak translation] post, messages in
                return translation?.shown(post: post, messages: messages, strings: strings)
            }
        }
        // The feeds' sponsored posts: a tap opens the ad's link, a long press or its badge its menu.
        var adActions: NewsFeedAdActions?
        if segment == 0 || segment == 1 {
            adActions = NewsFeedAdActions(open: { [weak self] ad in
                self?.openAd(ad, fromForYou: segment == 0)
            }, menu: { [weak self] source, ad in
                guard let self, let peer = ad.message.author, let card = self.previewCard(peer: peer, messages: [ad.message], translationBadge: nil), let opaqueId = ad.attribute?.opaqueId else {
                    return
                }
                self.openAdMenu?(source, NewsAdMenu(ad: ad, card: card, remove: { [weak self] in
                    guard let self else {
                        return
                    }
                    if segment == 0 {
                        self.forYou.removeAd(opaqueId: opaqueId)
                    } else {
                        self.added.removeAd(opaqueId: opaqueId)
                    }
                }))
            })
        }
        return NewsFeedItemEnvironment(context: self.context, presentationData: self.presentationData, skeletonRowLayout: self.skeletonRowLayout(), rowLoading: list.rowLoading, openPost: { [weak self] peer, messageId, chatTranslation in
            self?.openPostFromList(peer: peer, messageId: messageId, analytics: analytics, chatTranslation: chatTranslation)
        }, postSwipe: postSwipe, feedback: feedback, postContextMenu: postContextMenu, displayMode: self.displayMode, expandedContent: { [weak self] message, identity in
            return self?.expandedContent(message: message, identity: identity, analytics: analytics, list: list)
        }, spoilerReveals: self.spoilerReveals, adActions: adActions, translatePost: translatePost)
    }

    /// A post as a long press's card shows it (`NewsPostPreviewController`): the expanded layout, whole, drawn at once.
    /// Nothing in it acts but its text's selection (`NewsPostPreviewNode`), so its other actions are empty.
    private func previewCard(peer: EnginePeer, messages: [EngineMessage], translationBadge: NewsPostTranslationBadge?) -> NewsFeedPostComponent? {
        guard let first = messages.first else {
            return nil
        }
        var newest = first
        for message in messages where message.timestamp > newest.timestamp {
            newest = message
        }
        let presentationData = self.presentationData
        let loading = NewsFeedRowLoading()
        loading.isSynchronous = true
        let content = NewsFeedPostExpandedContent(presentationData: presentationData, accountPeer: self.accountPeer, isTextExpanded: true, toggleTextExpanded: {
        }, openUrl: { _ in
        }, openMedia: { _, _, _ in
            return false
        }, openPeer: { _ in
        }, openInstantPage: { _ in
        }, openMessage: { _ in
        }, textSelection: ChatMessageFeedTextSelection(rootNode: { [weak self] in
            // The selection's menu keeps to its root's bounds in the window: the screen's, as a chat's to the chat's.
            return self
        }, presentInGlobalOverlay: { [weak self] controller, arguments in
            self?.controller?.presentInGlobalOverlay(controller, with: arguments)
        }, perform: { [weak self] action in
            self?.performPreviewTextAction(action)
        }))
        return NewsFeedPostComponent(
            context: self.context,
            theme: presentationData.theme,
            strings: presentationData.strings,
            dateTimeFormat: presentationData.dateTimeFormat,
            nameDisplayOrder: presentationData.nameDisplayOrder,
            peer: peer,
            messages: messages,
            timestamp: newest.timestamp,
            loading: loading,
            reduceMotion: presentationData.reduceMotion,
            displayMode: .expanded,
            expanded: content,
            spoilerReveals: self.spoilerReveals,
            isPreview: true,
            translationBadge: translationBadge,
            typography: NewsFeedTypography(lists: presentationData),
            action: {
            }
        )
    }

    /// The card's text selection's menu, as a chat's message menu performs it (`ChatControllerImpl`'s
    /// `performTextSelectionAction`): Share and Translate close the post's menu first.
    private func performPreviewTextAction(_ action: ChatMessageFeedTextSelectionAction) {
        switch action {
        case let .copy(text):
            storeAttributedTextInPasteboard(text)
        case let .share(text):
            self.controller?.dismissPostMenu(then: { [weak self] in
                guard let self, let controller = self.controller else {
                    return
                }
                let shareScreen = self.context.sharedContext.makeShareScreen(context: self.context, params: ShareControllerParams(subject: .text(text), externalShare: true))
                // A sheet covers News (reads.md §3), as the post's own Share does.
                shareScreen.acceptsFocusWhenInOverlay = true
                controller.present(shareScreen, in: .window(.root))
            })
        case let .lookUp(text):
            let referenceController = UIReferenceLibraryViewController(term: text)
            if let window = self.view.window {
                referenceController.popoverPresentationController?.sourceView = window
                referenceController.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
                window.rootViewController?.present(referenceController, animated: true)
            }
        case let .speak(text):
            if let speechHolder = speakText(text: text) {
                speechHolder.completion = { [weak self, weak speechHolder] in
                    if let self, self.currentSpeechHolder === speechHolder {
                        self.currentSpeechHolder = nil
                    }
                }
                self.currentSpeechHolder = speechHolder
            }
        case let .translate(text, entities, canCopy):
            self.controller?.dismissPostMenu(then: { [weak self] in
                self?.openTranslation(text: text, entities: entities, canCopy: canCopy)
            })
        }
    }

    /// The translation sheet for a piece of a post, as a chat opens it for a message's: the system's where the server
    /// asks for it, the app's otherwise.
    private func openTranslation(text: String, entities: [MessageTextEntity], canCopy: Bool) {
        let context = self.context
        let _ = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            guard let self else {
                return
            }
            let translationSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? TranslationSettings.defaultSettings
            let (_, language) = canTranslateText(context: context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages)
            var useSystemTranslation = false
            if case .system = TranslationConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).manual, #available(iOS 18.0, *) {
                useSystemTranslation = true
            }
            if useSystemTranslation {
                presentTranslateScreen(context: context, text: text, entities: entities, canCopy: canCopy, fromLanguage: language, ignoredLanguages: translationSettings.ignoredLanguages, display: { [weak self] controller in
                    self?.controller?.push(controller)
                })
                return
            }
            let presentationData = self.presentationData
            Task { @MainActor [weak self] in
                let screen = await context.sharedContext.makeTextProcessingScreen(context: context, theme: nil, mode: .translate(fromLanguage: language, applyResult: nil), inputText: .plain(text: text, entities: entities), copyResult: canCopy ? { [weak self] result in
                    guard case let .plain(text, entities) = result else {
                        return
                    }
                    storeMessageTextInPasteboard(text, entities: entities)
                    self?.controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in
                        return false
                    }), in: .window(.root))
                } : nil, translateChat: nil)
                // A sheet covers News (reads.md §3), as Share does: taking the focus, it ends News' reads until it closes.
                screen.acceptsFocusWhenInOverlay = true
                self?.controller?.present(screen, in: .window(.root))
            }
        })
    }

    /// A sponsored post tapped: its link, and the click reported (not the debug fixture's).
    private func openAd(_ ad: NewsFeedAd, fromForYou: Bool) {
        guard let attribute = ad.attribute else {
            return
        }
        self.openAdLink(attribute, media: false, fromForYou: fromForYou)
    }

    /// An ad's link opened from the row (`media`: from its picture), the click reported (not the debug fixture's).
    private func openAdLink(_ attribute: AdMessageAttribute, media: Bool, fromForYou: Bool) {
        if attribute.opaqueId != NewsFeedAd.debugFixtureOpaqueId {
            self.context.engine.messages.markAdAction(opaqueId: attribute.opaqueId, media: media, fullscreen: false)
        }
        self.openUrl(attribute.url, fromForYou: fromForYou)
    }

    /// A sponsored post half on screen while its feed is shown and read: seen, reported once per screen (not the debug
    /// fixture's), and from then on it keeps its post (`markAdShown`).
    private func reportAdViews() {
        guard self.isScreenVisible, self.isInForeground, !self.isCovered, !self.isSearchActive else {
            return
        }
        let list: NewsFeedListView
        let shownAds: [NewsAdIdentity: NewsFeedAd]
        switch self.selectedSegment {
        case 0:
            list = self.forYouList
            shownAds = self.forYou.shownAds
        case 1:
            list = self.addedList
            shownAds = self.added.shownAds
        default:
            return
        }
        for identity in list.halfVisibleItemIdentities {
            guard let adIdentity = identity.base as? NewsAdIdentity, let ad = shownAds[adIdentity] else {
                continue
            }
            if self.selectedSegment == 0 {
                self.forYou.markAdShown(opaqueId: adIdentity.opaqueId)
            } else {
                self.added.markAdShown(opaqueId: adIdentity.opaqueId)
            }
            if self.reportedAdViews.insert(adIdentity.opaqueId).inserted, !ad.isDebugFixture {
                self.context.engine.messages.markAdAsSeen(opaqueId: adIdentity.opaqueId)
            }
        }
    }

    /// A For you post row's swipe action (spec §3): Interesting (the left side) likes the post; Not Interested (the
    /// right side) starts the tab's "Post hidden" flow, which dislikes it.
    private func postSwipeAction(_ action: NewsPostSwipeAction, messageId: EngineMessage.Id, post: AnyHashable, feedback: NewsPostFeedbackController?) {
        switch action {
        case .notInterested:
            feedback?.notInterested(post: post, messageId: messageId)
        case .interesting:
            self.castVote(.like, messageId: messageId)
        }
    }

    private func castVote(_ vote: NewsPostVote, messageId: EngineMessage.Id) {
        if let request = self.voteQueue.cast(vote, messageId: messageId) {
            self.sendVote(request)
        }
    }

    private func sendVote(_ request: NewsPostVoteRequest) {
        let feed = self.context.engine.feed
        let signal: Signal<Bool, NoError>
        switch request.vote {
        case .like:
            signal = feed.likePost(id: request.messageId)
        case .dislike:
            signal = feed.dislikePost(id: request.messageId)
        }
        // Not tied to the screen: a vote that was cast goes out.
        var answered = false
        let _ = (signal
        |> deliverOnMainQueue).start(next: { value in
            answered = value
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            // The queue first, so what holds For you's load-more is known when the dislike's end is handled.
            let end = self.voteQueue.finished(answered: answered)
            if let restoredPost = end.restoredPost {
                // The server took an Undo's like: its post goes back into the stored feed (`NewsPostVoteEnd`).
                self.forYou.setPostDisliked(messageId: restoredPost, disliked: false)
            }
            if request.vote == .dislike {
                self.forYouDislikeEnded(taken: answered)
            }
            if let next = end.next {
                self.sendVote(next)
            }
        })
    }

    /// A dislike's request ended. Taken (`feed.dislikePost` answered true), the posts below the screen were picked before
    /// it, so they go and the next load-more follows it, sent again at once unless another dislike is still to come. A
    /// load-more asked while the dislike was out waited (`NewsHeldLoadMore`) and goes once nothing holds it
    /// (`loadMoreHoldMayHaveEnded`, at the end of this); the bottom edge is asked again too: when the cut's state lands
    /// (`rechecksForYouEdgeAfterCut`), or at once when nothing changed. On a later turn: never mid-layout, the feed
    /// pushes its state at once.
    private func forYouDislikeEnded(taken: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            // It held the load-more until now: one asked meanwhile would be cut with the tail.
            self.voteQueue.dislikeEndHandled()
            let holdsLoadMore = self.voteQueue.holdsLoadMore
            var changed = false
            if taken {
                // Armed first: the cut's state can reach the list before the call returns.
                let wasRechecking = self.rechecksForYouEdgeAfterCut
                self.rechecksForYouEdgeAfterCut = true
                changed = self.forYou.dropUnseenTail(
                    shownPostIdentities: Set(self.forYouList.drawnItemIdentities.map(newsFeedRowPostIdentity)),
                    interestsShown: self.forYouList.drawnItemIdentities.contains(AnyHashable("interests")),
                    restartsLoadMore: !holdsLoadMore
                )
                if !changed {
                    self.rechecksForYouEdgeAfterCut = wasRechecking
                }
            }
            if !changed && !holdsLoadMore {
                self.recheckForYouBottomEdge()
            }
            // A load-more asked for meanwhile (the bottom edge, a Retry) goes now, unless the cut sent it again already.
            self.forYou.loadMoreHoldMayHaveEnded()
        }
    }

    /// The header follows the selected list's scrolling: its offset reports while it rests or is dragged, the recording
    /// (`headerBake`) while it flies.
    private func bindScrolling(of list: NewsFeedListView) {
        // What the list shows starts at the header's bottom edge (`newsFeedViewport`). The header's coordinates are the
        // screen's; the rows' top inset is the layout's own top inset plus the resting header's.
        list.headerBottom = { [weak self] in
            guard let self, let geometry = self.headerView.geometry else {
                return nil
            }
            return self.headerView.currentBottom + (self.listInsets.top - geometry.listTopInset)
        }
        list.onScrollOffsetChanged = { [weak self, weak list] offset, transition in
            guard let self, let list else {
                return
            }
            self.refreshController.listMoved()
            self.updateScrollsOnMainThread(list)
            guard self.activeList === list else {
                return
            }
            // A pass during a recorded flight (a load, a live post) leaves the header to the recording.
            guard newsHeaderAppliesOffsetReport(isFlightRecorded: self.headerBake?.isBaked ?? false) else {
                return
            }
            // Scroll to top scrolls programmatically: the header unfolds with it.
            self.updateNavigationScrolling(offset: offset, transition: ComponentTransition(transition))
        }
        list.onFlightChanged = { [weak self, weak list] flight in
            guard let self, let list else {
                return
            }
            self.headerFlightChanged(flight, list: list)
        }
        list.onFlightBraked = { [weak self, weak list] braked in
            guard let self, let list, self.activeList === list, let timeline = list.referenceTimeline(braked.timeline) else {
                return
            }
            for bake in [self.headerBake, self.dropBake] {
                if let bake, bake.isBaked {
                    bake.brake(to: timeline, clock: list.flightClock)
                }
            }
        }
        list.onFlightTick = { [weak self, weak list] time in
            guard let self, let list else {
                return
            }
            guard self.activeList === list else {
                return
            }
            // A flight published before row 0 loaded is recorded once a tick finds it (a flight resting in the fold may
            // not be published again).
            if let bake = self.headerBake, newsHeaderRecordsOnTick(isRecorded: bake.isBaked, triedWithFirstRow: self.flightTriedWithFirstRow, firstRowLoaded: list.hasFirstRowLoaded), let flight = list.currentFlight {
                self.headerFlightChanged(flight, list: list)
            }
            if let bake = self.headerBake, bake.isBaked {
                bake.tick(at: time)
            } else {
                // Not recorded (row 0 is not loaded, or the header holds one pose all the way): as reported.
                self.updateNavigationScrolling(offset: list.scrollOffset(settled: false), transition: .immediate)
            }
        }
        list.onDragBegan = { [weak self, weak list] in
            guard let self, let list else {
                return
            }
            // A trackpad's drag begins before it catches a running flight, whose brake and end finish the recording.
            if self.activeList === list, newsHeaderRecordingEndsAtDragBegin(flightIsRunning: list.coreList.isScrollFlightActive) {
                self.endHeaderRecording()
            }
            self.updateScrollsOnMainThread(list)
        }
        list.onScrollingEnded = { [weak self, weak list] in
            if let self, let list {
                self.updateScrollsOnMainThread(list)
            }
            guard let self, let list, self.activeList === list else {
                return
            }
            // Where the list rests, in case a programmatic pass landed short of what it reported (a list too
            // short to fold the search away): the header never stays folded over an unfolded list.
            self.updateNavigationScrolling(offset: self.navigationScrollOffset(settled: false), transition: .immediate)
            // A search the pinch folded opens once the list rests after it; otherwise a half-hidden one snaps.
            if !self.openSearchFoldedByPinch() {
                self.snapNavigationBar()
            }
        }
    }

    private func bindAddedList(_ list: NewsFeedListView) {
        list.reduceMotion = self.presentationData.reduceMotion
        list.accentColor = self.presentationData.theme.list.itemAccentColor
        list.onEdgeReached = { [weak self] edge in
            switch edge {
            case .top:
                self?.added.feed.loadNewer()
            case .bottom:
                self?.added.feed.loadOlder()
            }
        }
        self.bindScrolling(of: list)
        list.onVisibleRowsChanged = { [weak self] in
            guard let self else {
                return
            }
            self.trackAddedReading()
            self.updatePill(transition: .immediate)
            self.reportAdViews()
            self.noteAddedPromptSeen()
        }
        list.onProgrammaticScroll = { [weak self] in
            guard let self else {
                return
            }
            self.trackAddedReading(settled: true)
            self.updatePill(transition: .immediate, settled: true)
        }
        list.onWillBeginDragging = { [weak self] in
            self?.addedUserScrolledSinceReposition = true
            self?.feedEvents.end()
        }
        list.readMetrics = self.makeReadMetrics(list: list)
        self.updateReadMetricsState()
    }

    /// Closes an open swipe in either feed (spec §5).
    private func closeSwipedRows(animated: Bool) {
        self.forYouList.closeSwipedRows(animated: animated)
        self.addedList.closeSwipedRows(animated: animated)
    }

    /// Closes an open swipe in either feed for a switch of the feed's mode: at once, the switch morphing the row.
    private func closeSwipedRowsForMorph() {
        self.forYouList.closeSwipedRowsForMorph()
        self.addedList.closeSwipedRowsForMorph()
    }

    private func updateLists(transition: CoreListTransition) {
        self.updateForYouList(transition: transition)
        self.updateAddedList(transition: transition)
    }

    private func updateForYouList(transition: CoreListTransition, anchorMode: CoreListAnchorMode = .automatic, animatesInsertions: Bool = true) {
        guard let (layout, _) = self.validLayout else {
            return
        }
        let environment = self.itemEnvironment(list: self.forYouList)
        let forYouRows = self.forYou.items(environment: environment)
        // Posts on screen switching between their original and their translation, and nothing else changing: the pass
        // runs on Show more's spring, the switched rows crossfading their text as a chat's message takes its translation.
        var transition = transition
        let switchedPosts = self.forYou.translation.takeSwitchedPosts()
        if transition.isImmediate, !switchedPosts.isEmpty, newsForYouTranslationSwitchAnimates(switchedPosts: switchedPosts, visibleRows: self.forYouList.visibleItemIdentities, rowsBefore: self.forYouList.items.map(\.identity), rowsAfter: forYouRows.items.map(\.identity), isFeedShown: self.isForYouFeedShown, isMoving: self.forYouList.isMoving) {
            transition = NewsScreenNode.displayModeTransition
            // The rows may grow or shrink: room for those pushed past the screen to slide, and those pulled in laid out.
            self.forYouList.prepareHeightChange(screens: 1.0, preloadsRows: true, duration: transition.duration)
        }
        self.forYouList.setShowsSkeleton(self.forYouSkeletonFloor.showsSkeleton(rowsAreLoading: forYouRows.isLoading, hasDecidedFirstContent: self.forYou.hasDecidedFirstContent, isOnScreen: self.isInHierarchy), theme: environment.presentationData.theme, rowLayout: environment.skeletonRowLayout)
        self.forYouHasPosts = forYouRows.hasPosts
        self.forYouList.update(size: layout.size, insets: self.listInsets, items: forYouRows.items, scrollTo: nil, anchorMode: anchorMode, animatesInsertions: animatesInsertions, transition: transition)
        self.recheckForYouEdgeIfGrown(count: forYouRows.items.count)
        self.updateForYouPill(transition: .immediate)
        // A pass that places an ad on screen fires no scroll callback: the ad is seen (and keeps its post) now, before
        // a batch landing above could move it off the screen.
        self.reportAdViews()
        // Nor does a pass that brings posts (a load, a refresh): they are handed to the translation now.
        self.scanForYouTranslations()
        // …or the pinch hint's row onto the screen.
        self.noteForYouPinchHintSeen()
        self.updateReady()
    }

    /// After a list pass: the rows the page starts with are in the list, not only known.
    private func updateReady() {
        guard !self.isReady, self.hasReadStoredTab else {
            return
        }
        let isDecided = self.selectedSegment == 0 ? self.forYou.hasDecidedFirstContent : self.added.hasDecidedFirstContent
        guard isDecided else {
            return
        }
        self.isReady = true
        self.readyValue.set(true)
    }

    private func updateAddedList(transition: CoreListTransition, anchorMode: CoreListAnchorMode = .preserveVisibleContent, animatesInsertions: Bool = true) {
        guard let (layout, _) = self.validLayout else {
            return
        }
        if self.added.jump == .loading && self.appliedAddedJump == nil {
            self.replaceAddedListForJump()
        }
        let environment = self.itemEnvironment(list: self.addedList)
        self.addedRows = self.added.rows(environment: environment)
        self.addedHasPosts = !self.addedRows.isLoading && self.addedRows.hasPostRows
        var listTransition = transition
        var scrollTo: CoreListScrollTarget?
        // The newest posts fade and rise in as after a reload; the posts the feed had come back without.
        let jump = self.added.jump
        self.addedList.setShowsSkeleton(self.addedSkeletonFloor.showsSkeleton(rowsAreLoading: self.addedRows.isLoading, hasDecidedFirstContent: self.added.hasDecidedFirstContent, isOnScreen: self.isInHierarchy), revealCascades: jump != .localTop, theme: environment.presentationData.theme, rowLayout: environment.skeletonRowLayout)
        if jump == .localTop {
            // At their top, under the skeleton fading out.
            scrollTo = CoreListScrollTarget(index: 0, pointOffset: 0.0)
        }
        let hasPosts = !self.addedRows.positions.isEmpty
        if self.pendingAddedReposition, hasPosts {
            self.pendingAddedReposition = false
            let anchor = self.added.state?.windowAnchor ?? .readMark
            // A jump to the newest is the user's own request; any other window replacement (the server page
            // replacing the snapshot) leaves a list the user has already scrolled where it is. A sources reload opens
            // at the top, where its prompt is, unless the user scrolled away meanwhile.
            let opensAtTop = self.addedSourcesReloadOpensAtTop
            self.addedSourcesReloadOpensAtTop = false
            if anchor == .top || !self.addedUserScrolledSinceReposition {
                self.addedUserScrolledSinceReposition = false
                if anchor == .readMark, !opensAtTop, let firstUnreadItemIndex = self.addedRows.firstUnreadItemIndex {
                    let viewportHeight = max(0.0, layout.size.height - self.listInsets.top - self.listInsets.bottom)
                    // The oldest unread post sits at the bottom of the viewport.
                    scrollTo = CoreListScrollTarget(index: firstUnreadItemIndex, resolve: { rowHeight, _ in
                        return max(0.0, viewportHeight - rowHeight)
                    })
                } else {
                    scrollTo = CoreListScrollTarget(index: 0, pointOffset: 0.0)
                }
            }
        }
        if scrollTo != nil {
            listTransition = .immediate
        }
        if jump == .loading && self.appliedAddedJump == nil {
            // The header unfolds with the slide.
            listTransition = NewsScreenNode.addedJumpCoreListTransition
        }
        self.addedList.update(size: layout.size, insets: self.listInsets, items: self.addedRows.items, scrollTo: scrollTo, anchorMode: anchorMode, animatesInsertions: animatesInsertions, transition: listTransition)
        if jump == .loading {
            self.appliedAddedJump = jump
        } else {
            if jump != nil {
                self.added.endJump()
            }
            self.appliedAddedJump = nil
        }

        self.recheckAddedEdgesIfGrown(count: self.addedRows.items.count)
        self.updatePill(transition: .immediate)
        self.trackAddedReading()
        // As For you's: an ad a pass places on screen is seen now, before a live post could move it.
        self.reportAdViews()
        self.noteAddedPromptSeen()
        self.updateReady()
    }

    /// The jump's slide, on the spring a scroll to top runs (CoreList and ComponentFlow emit the same one at 0.5 s), so
    /// the header unfolds with it.
    private static let addedJumpTransition: ComponentTransition = .spring(duration: 0.5)
    private static let addedJumpCoreListTransition: CoreListTransition = .spring(duration: 0.5)

    /// A jump to the newest posts: the list being read stops updating and slides down out of the screen, cut at its
    /// topmost post's top edge so only the posts on screen leave, while a new list slides in on top of it, with its
    /// skeleton, to the top. The new list is the Added list from now on.
    private func replaceAddedListForJump() {
        let oldList = self.addedList
        // A recording of the list leaving ends where it is.
        if self.recordedList === oldList {
            self.endHeaderRecording()
        }
        let newList = NewsFeedListView()
        newList.frame = oldList.frame
        newList.isHidden = oldList.isHidden
        self.listsContainerNode.view.insertSubview(newList, aboveSubview: oldList)
        oldList.detach()
        self.addedList = newList
        self.bindAddedList(newList)
        self.updateFloatingDisplayTop()

        let height = oldList.bounds.height
        // The topmost post showing below the header; rows wholly under the header stay behind.
        let headerBottom = self.headerView.currentBottom
        let clipY = oldList.visibleRowFrames().filter({ $0.frame.maxY > headerBottom }).map(\.frame.minY).min() ?? self.listInsets.top
        let mask = CALayer()
        mask.backgroundColor = UIColor.black.cgColor
        mask.frame = CGRect(x: 0.0, y: clipY, width: oldList.bounds.width, height: max(0.0, height - clipY))
        oldList.layer.mask = mask

        // Both travel the same distance, so the new list's bottom stays on the old one's cut: the old one leaves at the
        // bottom of the screen as the new one lands. The skeleton reaches below the new list's bounds by the top inset,
        // so the list is clipped while it slides.
        let distance = height - clipY
        let transition = NewsScreenNode.addedJumpTransition
        oldList.center = CGPoint(x: oldList.center.x, y: oldList.center.y + distance)
        transition.animatePosition(view: oldList, from: CGPoint(x: 0.0, y: -distance), to: CGPoint(), additive: true, completion: { [weak oldList] _ in
            oldList?.removeFromSuperview()
        })
        newList.clipsToBounds = true
        transition.animatePosition(view: newList, from: CGPoint(x: 0.0, y: -distance), to: CGPoint(), additive: true, completion: { [weak newList] _ in
            newList?.clipsToBounds = false
        })
    }

    /// CoreList reports an edge only on entering it; after a page grows a list while it is still at the edge,
    /// ask again. Only on growth, so a failing request is not retried in a loop.
    private func recheckForYouEdgeIfGrown(count: Int) {
        let grew = count > self.previousForYouCount
        self.previousForYouCount = count
        guard grew else {
            return
        }
        self.recheckForYouBottomEdge()
    }

    /// On the next turn: CoreList reports the edge at the end of a pass.
    private func recheckForYouBottomEdge() {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if self.forYouList.coreList.reachedLoadedEdges.contains(.bottom) {
                self.forYou.loadMoreAtBottom()
            }
        }
    }

    private func recheckAddedEdgesIfGrown(count: Int) {
        let grew = count > self.previousAddedCount
        self.previousAddedCount = count
        guard grew else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if self.addedList.coreList.reachedLoadedEdges.contains(.bottom) {
                self.added.feed.loadOlder()
            }
            if self.addedList.coreList.reachedLoadedEdges.contains(.top) {
                self.added.feed.loadNewer()
            }
        }
    }

    private func trackAddedReading(settled: Bool = false) {
        // Debug Settings' Skip Read History, as chats and stories follow it.
        guard self.isScreenVisible, self.selectedSegment == 1, !self.isSearchActive, !self.context.sharedContext.immediateExperimentalUISettings.skipReadHistory else {
            return
        }
        let positions = self.addedRows.positions
        let visible = self.addedList.visibleRowFrames(settled: settled).compactMap { row -> NewsVisibleRow? in
            guard let position = positions[row.index] else {
                return nil
            }
            return NewsVisibleRow(position: position, frame: row.frame)
        }
        if let position = newsNewestFullyVisiblePosition(rows: visible, viewport: self.addedList.viewport) {
            self.added.feed.markRead(upTo: position)
        }
    }

    /// Added's New posts pill.
    private func updatePill(transition: ComponentTransition, settled: Bool = false) {
        guard self.validLayout != nil else {
            return
        }
        var title: String?
        // The pill lives on the Added page, so it shows only where that page does, and slides with it. A jump in
        // progress is its action already under way.
        if !self.isSearchActive, self.added.jump == nil, let state = self.added.state {
            if state.hasNewer {
                title = "↑ " + self.presentationData.strings.News_NewPostsPill
            } else if let readMax = state.readMaxPosition {
                let viewport = self.addedList.viewport
                if let firstVisible = self.addedList.visibleRowFrames(settled: settled).first(where: { $0.frame.maxY > viewport.minY + 1.0 }) {
                    var unreadAbove = 0
                    for (index, position) in self.addedRows.positions where index < firstVisible.index && position > readMax {
                        unreadAbove += 1
                    }
                    if unreadAbove > 0 {
                        title = "↑ " + self.newPostsCountText(unreadAbove)
                    }
                }
            }
        }
        self.placePill(self.pill, in: self.addedOverlayView, title: title, action: { [weak self] in
            self?.goToTopOfAdded()
        }, transition: transition)
    }

    /// "N new": the language pack's plain translation where it has no plural forms for the key
    /// (`newsPackPlainCountFormat`), which the generated plural accessor would show in English. Resolved once per strings
    /// object: the pill updates on every visible-rows change, and the packs bridge to Swift dictionaries by copying.
    private func newPostsCountText(_ count: Int) -> String {
        let strings = self.presentationData.strings
        let format: String?
        if let cached = self.newPostsCountFormat, cached.strings === strings {
            format = cached.format
        } else {
            var packs: [[String: String]] = [strings.primaryComponent.dict]
            if let secondary = strings.secondaryComponent {
                packs.append(secondary.dict)
            }
            format = newsPackPlainCountFormat(key: "News.NewPostsCount", packs: packs)
            self.newPostsCountFormat = (strings, format)
        }
        let value = Int32(clamping: count)
        if let format {
            return newsFormatCount(format, count: presentationStringsFormattedNumber(value, self.presentationData.dateTimeFormat.groupingSeparator))
        }
        return strings.News_NewPostsCount(value)
    }

    /// For you's New posts pill: shown while the feed offers a fresh one (`NewsForYouFeedBinding.offersFreshFeed`, after
    /// some time away), without Added's count, and not over the search. Its tap brings the fresh feed in from the top,
    /// under the skeleton (`takeFreshFeed`).
    private func updateForYouPill(transition: ComponentTransition) {
        guard self.validLayout != nil else {
            return
        }
        var title: String?
        if !self.isSearchActive, self.forYou.offersFreshFeed {
            title = "↑ " + self.presentationData.strings.News_NewPostsPill
        }
        self.placePill(self.forYouPill, in: self.forYouOverlayView, title: title, action: { [weak self] in
            self?.forYou.takeFreshFeed()
        }, appearsWith: self.forYouList, transition: transition)
    }

    /// A page's pill, centred 8 pt under the header's edge, or hidden without a title. One that appears while
    /// `appearsWith`'s rows cascade in (a fresh feed kept: the skeleton goes, the rows come back) fades in with the first
    /// row (`newsPillAppearDelay`), not ahead of the rows.
    private func placePill(_ pill: ComponentView<Empty>, in overlayView: UIView, title: String?, action: @escaping () -> Void, appearsWith list: NewsFeedListView? = nil, transition: ComponentTransition) {
        guard let (layout, _) = self.validLayout else {
            return
        }
        guard let title else {
            if let view = pill.view {
                // The fade-in with the cascade (below) is keyed "opacity": an immediate hide removes it, an animated one
                // fades from what it shows (rather than from the model's 1, a flash), as for any alpha transition.
                transition.setAlpha(view: view, alpha: 0.0)
                view.isUserInteractionEnabled = false
            }
            return
        }
        let size = pill.update(
            transition: transition,
            component: AnyComponent(NewsNewPostsPillComponent(theme: self.presentationData.theme, title: title, action: action)),
            environment: {},
            containerSize: CGSize(width: layout.size.width - 32.0, height: 36.0)
        )
        if let view = pill.view {
            let isNew = view.superview == nil
            let appears = isNew || view.alpha == 0.0
            let changesSize = view.bounds.size != size
            if isNew {
                // Moved like the header's tabs, with an additive position.
                view.layer.anchorPoint = CGPoint()
                // The page's origin is the screen's top, so the header-relative position holds.
                overlayView.addSubview(view)
            }
            view.isUserInteractionEnabled = true
            transition.setAlpha(view: view, alpha: 1.0)
            // In its window: the delay converts to the layer's clock.
            if appears, view.window != nil, let delay = newsPillAppearDelay(cascadeElapsed: list?.cascadeElapsed) {
                view.layer.add(NewsSpring.appear.makeAnimation(keyPath: "opacity", from: 0.0 as NSNumber, to: 1.0 as NSNumber, delay: delay, on: view.layer), forKey: "opacity")
            }
            // Additive, so an immediate update (a new count) leaves a header animation in flight running.
            // On the island's axis: the band's centre (`newsBandCenter`).
            let centerX = newsBandCenter(width: layout.size.width, leftInset: layout.safeInsets.left, rightInset: layout.safeInsets.right)
            transition.setFrameWithAdditivePosition(view: view, frame: CGRect(origin: CGPoint(x: floor(centerX - size.width * 0.5), y: self.pillOriginY()), size: size))
            // A recording asked for its layers once: one that appears, or one that recentres for a new width, is
            // recorded again with the header.
            if let bake = self.headerBake, newsHeaderRecordingTakesPillChange(isRecorded: bake.isBaked, pillIsNew: isNew, pillSizeChanged: changesSize) {
                bake.rebake()
            }
        }
    }

    /// 8 pt below the header's current bottom edge, which rises as the search scrolls under the top row (and drops
    /// with an overscroll).
    private func pillOriginY() -> CGFloat {
        return self.headerView.currentBottom + 8.0
    }

    /// Moves the pills with the header's tabs, on the same transition.
    private func updatePillPosition(transition: ComponentTransition) {
        for pill in [self.pill, self.forYouPill] {
            guard let view = pill.view, view.superview != nil else {
                continue
            }
            var frame = view.frame
            frame.origin.y = self.pillOriginY()
            transition.setFrameWithAdditivePosition(view: view, frame: frame)
        }
    }

    // MARK: Recording the header onto flights

    /// The recording of the header and the two pills (placed from the header's bottom edge) onto the active feed's
    /// flights. The refresh drop inside the header is `dropBake`'s.
    private func makeHeaderBake() -> MotionBake {
        return MotionBake(roots: { [weak self] in
            guard let self else {
                return []
            }
            var roots: [CALayer] = [self.headerView.layer]
            for pill in [self.pill, self.forYouPill] {
                if let view = pill.view, view.superview != nil {
                    roots.append(view.layer)
                }
            }
            return roots
        }, inputKey: { [weak self] offset in
            guard let geometry = self?.headerView.geometry else {
                return offset
            }
            return newsHeaderPoseInput(listOffset: offset, blockHeight: geometry.blockHeight)
        }, kinks: { [weak self] in
            guard let geometry = self?.headerView.geometry else {
                return []
            }
            return newsHeaderRecordingKinks(blockHeight: geometry.blockHeight)
        }, excludedSubtrees: { [weak self] in
            guard let self else {
                return []
            }
            return [self.headerView.segmentNode.refreshDrop.glassView.layer]
        }, pass: { [weak self] offset, mode in
            return self?.headerBakePass(offset: offset, mode: mode) ?? false
        })
    }

    /// The recording of the refresh drop: a fling's bounce at the top grows it out of the island
    /// (`NewsRefreshModel.idleDropPose`). Its glass's shape is its layer's `cornerRadius` (`.roundedRect`; the private
    /// `cornerRadii` is captured too), the sticker's frames are its mask's `contents`, and its glass stays on at every
    /// vertex (`newsRefreshDropGlassIsOn`).
    private func makeDropBake() -> MotionBake {
        return MotionBake(roots: { [weak self] in
            guard let self else {
                return []
            }
            return [self.headerView.segmentNode.refreshDrop.glassView.layer]
        }, captures: [.cornerRadii, .contents, .masks], inputKey: { offset in
            return newsRefreshDropPoseInput(listOffset: offset)
        }, kinks: {
            return [0.0]
        }, pass: { [weak self] offset, mode in
            return self?.dropBakePass(offset: offset, mode: mode) ?? false
        })
    }

    /// The drop's recording pass at a list offset: the idle drop, while no refresh runs (a running refresh draws its
    /// own). It records nothing while the search holds the header; it applies there too, which turns the glass off.
    private func dropBakePass(offset: CGFloat, mode: MotionBake.PassMode) -> Bool {
        guard self.refreshController.isIdle, let input = self.refreshInput(page: self.selectedSegment) else {
            return false
        }
        let pose = NewsRefreshModel.idleDropPose(gap: max(0.0, -offset), canPull: input.canPull)
        switch mode {
        case .record:
            guard !self.isSearchActive else {
                return false
            }
            self.headerView.segmentNode.updateRefreshDrop(pose: pose, theme: self.presentationData.theme, isRecording: true)
        case .apply:
            self.headerView.segmentNode.updateRefreshDrop(pose: pose, theme: self.presentationData.theme)
        case .events:
            break
        }
        return true
    }

    /// The recording's pass at a list offset. It declines while the search holds the header.
    private func headerBakePass(offset: CGFloat, mode: MotionBake.PassMode) -> Bool {
        guard !self.isSearchActive, self.headerView.geometry != nil else {
            return false
        }
        switch mode {
        case .apply:
            self.updateNavigationScrolling(offset: .known(offset), transition: .immediate)
        case .record:
            self.headerView.applyScroll(listOffset: offset, transition: .immediate, mode: .record)
            self.updatePillPosition(transition: .immediate)
        case .events:
            self.headerView.applyScroll(listOffset: offset, transition: .immediate, mode: .events)
        }
        return true
    }

    /// The header's input for a list offset, as `updateNavigationScrolling` reads it: folded with no row 0 loaded.
    private func headerInput(_ offset: NewsFeedListView.ScrollOffset) -> CGFloat {
        return offset.knownValue ?? (self.headerView.geometry?.blockHeight ?? 0.0)
    }

    /// A flight of `list` starts, re-bakes or splices (recorded), or ends (settled where the list is).
    private func headerFlightChanged(_ flight: ScrollFlight?, list: NewsFeedListView) {
        defer {
            self.updateScrollsOnMainThread(list)
        }
        guard self.activeList === list, !self.isSearchActive, let headerBake = self.headerBake, let dropBake = self.dropBake else {
            return
        }
        let bakes = [headerBake, dropBake]
        if let flight {
            self.recordedList = list
            let timeline = list.referenceTimeline(flight.timeline)
            self.flightTriedWithFirstRow = timeline != nil
            if let timeline {
                for bake in bakes {
                    bake.bake(timeline, clock: list.flightClock)
                }
            } else {
                // Row 0 is not loaded: the whole flight is past the header, which holds its folded pose.
                let offset = self.headerInput(list.scrollOffset(settled: false))
                for bake in bakes {
                    bake.end(at: offset)
                }
            }
        } else {
            // A snap started at this flight's end already flies, recorded.
            guard newsHeaderSettlesAtFlightEnd(anotherFlightRunning: list.coreList.isScrollFlightActive) else {
                return
            }
            self.recordedList = nil
            self.flightTriedWithFirstRow = false
            let offset = self.headerInput(list.scrollOffset(settled: false))
            for bake in bakes {
                bake.settle(at: offset)
            }
            // The refresh controller takes the drop back.
            self.refreshController.listMoved()
        }
    }

    /// Ends a running recording where the active list is (a drag, the search, a page leaving).
    private func endHeaderRecording() {
        self.recordedList = nil
        let offset = self.headerInput(self.activeList.scrollOffset(settled: false))
        for bake in [self.headerBake, self.dropBake] {
            if let bake, bake.isBaked {
                bake.end(at: offset)
            }
        }
    }

    /// Main-thread physics while `list`'s refresh pull runs (`newsFeedScrollsOnMainThread`), render-server flights
    /// otherwise.
    private func updateScrollsOnMainThread(_ list: NewsFeedListView) {
        let page = list === self.forYouList ? 0 : 1
        list.scrollsOnMainThread = newsFeedScrollsOnMainThread(current: list.scrollsOnMainThread, isDragging: list.isDragging, pullDistance: list.pullDistance, refreshIsIdle: self.refreshController.refreshPage != page, refreshHold: list.refreshHold, isMoving: list.isMoving)
    }

    /// The floating avatars stick on the header's folding edge, which CoreList solves from the top row
    /// (`.followsFirstRow`, at rest and along flights), except while the header follows something else (the search):
    /// `updateNavigationScrolling` then writes the edge each frame.
    private var floatingDisplayTopFollowsRows: Bool {
        return !self.isSearchActive
    }

    private func updateFloatingDisplayTop() {
        guard let geometry = self.headerView.geometry else {
            return
        }
        // The header's bottom edge (`currentBottom`): the top row's top through the fold, then held.
        let top: CoreListAttachmentDisplayTop = self.floatingDisplayTopFollowsRows ? .followsFirstRow(minimum: newsFloatingDisplayTopMinimum(geometry: geometry)) : .insets
        self.forYouList.setFloatingDisplayTop(top)
        self.addedList.setFloatingDisplayTop(top)
        if !self.floatingDisplayTopFollowsRows {
            self.forYouList.setFloatingTopInset(self.headerView.currentBottom)
            self.addedList.setFloatingTopInset(self.headerView.currentBottom)
        }
    }

    // MARK: Header

    private func updateHeader(layout: ContainerViewLayout, transition: ComponentTransition) -> NewsHeaderGeometry {
        transition.setFrame(view: self.headerView, frame: CGRect(origin: CGPoint(), size: layout.size))
        // iPhone Duo: the Compact / Expanded switch goes into the side strip above the vertical tab bar, as Chats'
        // buttons do.
        var sideColumn: SideColumnRegion?
        if let controller = self.controller {
            let reservedBelow = (controller.parent as? TabBarController)?.verticalTabBarFrame(for: layout)
            sideColumn = sideColumnRegion(layout: layout, minY: (layout.statusBarHeight ?? 0.0) + 8.0, reservedBelow: reservedBelow)
        }
        return self.headerView.update(params: NewsHeaderView.Params(
            context: self.context,
            theme: self.presentationData.theme,
            strings: self.presentationData.strings,
            layout: layout,
            isSearchActive: self.isSearchActive,
            selectedSegment: self.tappedSegment ?? self.selectedSegment,
            sideColumn: sideColumn,
            showsSettings: isNewsFeedEnabled(appConfiguration: self.context.currentAppConfiguration.with { $0 }, isPremium: self.context.isPremium)
        ), transition: transition)
    }

    /// The header follows the selected list.
    private func navigationScrollOffset(settled: Bool) -> NewsFeedListView.ScrollOffset {
        return self.activeList.scrollOffset(settled: settled)
    }

    private func updateNavigationScrolling(offset scrollOffset: NewsFeedListView.ScrollOffset, transition: ComponentTransition) {
        var offset: CGFloat
        switch scrollOffset {
        case let .known(value):
            offset = value
        case .unknown:
            // The first row is not loaded: the list is scrolled well past the search, which is folded away.
            offset = self.headerView.geometry?.blockHeight ?? 0.0
        }
        if self.isSearchActive {
            offset = 0.0
        }
        self.headerView.applyScroll(listOffset: offset, transition: transition)
        self.updatePillPosition(transition: transition)
        if !self.floatingDisplayTopFollowsRows {
            // The floating avatars follow the header's edge, which the search block's travel has just moved.
            let floatingTop = self.headerView.currentBottom
            self.forYouList.setFloatingTopInset(floatingTop)
            self.addedList.setFloatingTopInset(floatingTop)
        }
    }

    /// A half-hidden search snaps open or shut when scrolling ends (as `ContactsControllerNode.contentScrollingEnded`).
    private func snapNavigationBar() {
        guard let geometry = self.headerView.geometry, let target = newsHeaderSnapTarget(blockOffset: self.headerView.blockOffset, blockHeight: geometry.blockHeight) else {
            return
        }
        // The engine's animated scroll, recorded as a fling is: the pills and the avatars' stick line follow it.
        self.activeList.animateScroll(toOffset: target)
    }

    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.validLayout = (layout, navigationBarHeight)

        let geometry = self.updateHeader(layout: layout, transition: ComponentTransition(transition))

        var insets = layout.insets(options: [.input])
        // The lists keep the resting header's inset while search is up (spec §11.3); search lays out under the
        // active bar.
        insets.top += geometry.listTopInset
        // The first row starts at the search field's bottom edge; rows carry their own top padding.
        self.listInsets = UIEdgeInsets(top: insets.top, left: layout.safeInsets.left, bottom: insets.bottom, right: layout.safeInsets.right)

        var searchInsets = layout.insets(options: [.input])
        let searchNavigationHeight = self.isSearchActive ? self.headerView.activeSearchNavigationHeight : geometry.listTopInset
        searchInsets.top += searchNavigationHeight
        let innerLayout = ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: searchInsets, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: layout.additionalInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet)
        if let searchDisplayController = self.searchDisplayController {
            searchDisplayController.containerLayoutUpdated(innerLayout, navigationBarHeight: searchNavigationHeight, transition: transition)
        }

        transition.updateFrame(node: self.listsContainerNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        self.layoutPages(transition: transition)
        self.updateLists(transition: CoreListTransition(transition))

        let edgeEffectHeight: CGFloat = layout.intrinsicInsets.bottom
        let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - edgeEffectHeight), size: CGSize(width: layout.size.width, height: edgeEffectHeight))
        transition.updateFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
        self.edgeEffectView.update(content: self.presentationData.theme.list.plainBackgroundColor, rect: edgeEffectFrame, edge: .bottom, edgeSize: edgeEffectFrame.height, transition: ComponentTransition(transition))

        // Settled: a programmatic scroll may still be animating toward it.
        self.updateNavigationScrolling(offset: self.navigationScrollOffset(settled: true), transition: ComponentTransition(transition))
        self.updateFloatingDisplayTop()
        // The header's layout changed under a running recording: record its flight again, if it is the active list's.
        if self.recordedList === self.activeList {
            self.headerBake?.rebake()
            self.dropBake?.rebake()
        } else {
            self.endHeaderRecording()
        }
    }

    // MARK: Pull to refresh

    /// The model's input for `page` (spec §1.1-1.2), in this node's coordinates. The lists fill the node vertically,
    /// so a list's y is the node's y.
    private func refreshInput(page: Int) -> NewsRefreshInput? {
        guard let (layout, _) = self.validLayout, let geometry = self.headerView.geometry else {
            return nil
        }
        let list = page == 0 ? self.forYouList : self.addedList
        let hasPosts = page == 0 ? self.forYouHasPosts : self.addedHasPosts
        let canPull = page == self.selectedSegment && hasPosts && !self.isSearchActive && self.tappedSegment == nil
        var firstPostTop: CGFloat?
        if let frame = list.firstRowFrame, frame.maxY > self.headerView.currentBottom, frame.minY < layout.size.height {
            firstPostTop = frame.minY
        }
        return NewsRefreshInput(
            gap: list.pullDistance,
            isDragging: list.isDragging,
            atEdge: list.isAtTopEdge,
            canPull: canPull,
            islandFrame: geometry.island,
            restingSearchFieldTop: geometry.topRow.maxY + NewsHeaderMetrics.searchFieldGap,
            firstPostTop: firstPostTop
        )
    }

    /// For you's state changed: its list takes it.
    private func forYouUpdated(transition: CoreListTransition, anchorMode: CoreListAnchorMode, animatesInsertions: Bool = true) {
        self.updateForYouList(transition: transition, anchorMode: anchorMode, animatesInsertions: animatesInsertions)
        // The feed drops a load-more while it refreshes: a bottom edge reached meanwhile under a pull is asked again once
        // it ends (a held batch adds no rows, so nothing else would); under another refresh it waited as loading
        // (`NewsHeldLoadMore`) and went at the binding's first state not refreshing, and asking again finds it out. So
        // is one a dislike's cut left the list at.
        let isRefreshing = self.forYou.state?.isRefreshing ?? false
        if (self.forYouWasRefreshing && !isRefreshing) || self.rechecksForYouEdgeAfterCut {
            self.rechecksForYouEdgeAfterCut = false
            self.recheckForYouBottomEdge()
        }
        self.forYouWasRefreshing = isRefreshing
    }

    /// For you is what is shown: the screen visible and uncovered, its page selected (no tap on the other one under way),
    /// no search over it.
    private var isForYouFeedShown: Bool {
        return self.isScreenVisible && !self.isCovered && self.selectedSegment == 0 && self.tappedSegment == nil && !self.isSearchActive
    }

    /// The refresh's result may be shown: the held-back posts become rows and lens in. `slides`: the list rests at its
    /// top, and they go in there while the old posts slide down on `NewsSpring.spread`; otherwise they arrive without
    /// moving what is being read (spec §1.6-1.7, §3). For you's old posts go once that has settled, when the pull
    /// brought enough new ones and every one of them that goes is below the rows drawn (`replaceFeedAfterPull`).
    private func revealPullRefresh(page: Int, slides: Bool) {
        let now = CACurrentMediaTime()
        let transition: CoreListTransition = slides ? NewsFeedListView.refreshInsertTransition : .immediate
        // At the top the new posts go above the old first one and stay in view; scrolled into the list, they arrive
        // above without moving what is being read.
        let list = page == 0 ? self.forYouList : self.addedList
        let anchorMode: CoreListAnchorMode = slides || list.isAtTopEdge ? .automatic : .preserveVisibleContent
        if page == 0 {
            self.forYou.revealPullRefresh(now: now)
            self.updateForYouList(transition: transition, anchorMode: anchorMode, animatesInsertions: false)
            // The old posts slide down off the screen first, so dropping them shows nothing; asked on a later turn (the
            // feed pushes its state at once, never inside a list pass), with the posts of the rows the list draws then
            // (under the header's and the tab bar's glass too; a feedback panel stands for its post). Only posts below
            // all of them may go: one going above the screen could be the row the next pass anchors to.
            Queue.mainQueue().after(transition.duration, { [weak self] in
                guard let self else {
                    return
                }
                self.forYou.replaceFeedAfterPull(shownPostIdentities: Set(self.forYouList.drawnItemIdentities.map(newsFeedRowPostIdentity)))
            })
        } else {
            self.added.revealPullRefresh(now: now)
            self.updateAddedList(transition: transition, anchorMode: anchorMode, animatesInsertions: false)
        }
    }

    // MARK: Search (as ContactsControllerNode, with the server's For you search as its results)

    func activateSearch(placeholderNode: SearchBarPlaceholderNode?) {
        guard let (layout, navigationBarHeight) = self.validLayout, self.searchDisplayController == nil else {
            return
        }
        self.refreshController.detach()
        self.closeSwipedRows(animated: false)
        // The search holds the header: a recording ends (before, while its pass still applies the header where the list
        // is), and the avatars follow its edge each frame.
        self.endHeaderRecording()
        self.isSearchActive = true
        self.updateFloatingDisplayTop()
        // The results cover the feeds: their videos stop.
        self.forYouList.isCovered = true
        self.addedList.isCovered = true

        let contentNode = NewsSearchContentNode(context: self.context, presentationData: self.presentationData, itemEnvironment: { [weak self] list in
            return self?.itemEnvironment(list: list)
        })
        contentNode.willBeginDragging = { [weak self] in
            self?.feedEvents.end()
        }
        self.searchContentNode = contentNode
        self.updateReadMetricsState()

        self.searchDisplayController = SearchDisplayController(presentationData: self.presentationData, mode: .navigation, contentNode: contentNode, cancel: { [weak self] in
            self?.requestDeactivateSearch?()
        }, fieldStyle: placeholderNode?.fieldStyle ?? .modern)
        self.searchDisplayController?.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
        self.searchDisplayController?.activate(insertSubnode: { [weak self] subnode, isSearchBar in
            guard let self else {
                return
            }
            if isSearchBar {
                self.headerView.searchContentNode?.addSubnode(subnode)
            } else {
                self.insertSubnode(subnode, aboveSubnode: self.listsContainerNode)
            }
        }, placeholder: placeholderNode)
        self.updatePill(transition: .immediate)
        self.updateForYouPill(transition: .immediate)
    }

    func deactivateSearch(placeholderNode: SearchBarPlaceholderNode?, animated: Bool) {
        self.isSearchActive = false
        self.updateFloatingDisplayTop()
        self.forYouList.isCovered = false
        self.addedList.isCovered = false
        self.searchContentNode?.endReadMetrics()
        if let searchDisplayController = self.searchDisplayController {
            searchDisplayController.deactivate(placeholder: placeholderNode, animated: animated)
            self.searchDisplayController = nil
        }
        self.searchContentNode = nil
        self.updatePill(transition: .immediate)
        self.updateForYouPill(transition: .immediate)
        self.updateReadMetricsState()
    }
}

/// Where a list's posts are shown, for News' analytics: the list's surface and its posts' recommendations.
struct NewsListAnalytics {
    let surface: EngineFeedSurface
    let recommendation: (EngineMessage.Id) -> EngineFeedRecommendation?
}

/// The settings sheet's saves, counted as they answer: the outcome once the last one did (`newsSettingsSaveOutcome`).
private final class NewsSettingsSaveRun {
    private let expected: Int
    private var results: [Bool] = []
    private let ended: (NewsSettingsSaveOutcome) -> Void

    init(expected: Int, ended: @escaping (NewsSettingsSaveOutcome) -> Void) {
        self.expected = expected
        self.ended = ended
    }

    func report(_ success: Bool) {
        self.results.append(success)
        if self.results.count == self.expected, let outcome = newsSettingsSaveOutcome(self.results) {
            self.ended(outcome)
        }
    }
}
