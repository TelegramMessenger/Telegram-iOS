import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ContextUI
import SearchUI
import ChatListHeaderComponent

/// The News tab: For you and Added feeds under the chat list's header and search.
public final class NewsScreen: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let _ready = Promise<Bool>()
    /// The page News opens on has what it starts with (`NewsScreenNode.ready`): a tab switch waits for it, so a cached
    /// feed is there in News's first frame instead of a frame or two after a blank list.
    override public var ready: Promise<Bool> {
        return self._ready
    }

    /// News draws its own header (no Display bar); its top row takes part in navigation transitions as a bar.
    override public var navigationBarTransitionSource: NavigationBarTransitionSource? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.newsNode.headerView
    }

    private var newsNode: NewsScreenNode {
        return self.displayNode as! NewsScreenNode
    }

    /// The tab bar's swipe between tabs takes the horizontal swipes the pager between For you and Added leaves
    /// (`NewsScreenNode.tabBarSwipeAllowedDirections`).
    override public func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        guard self.isNodeLoaded else {
            return []
        }
        return self.newsNode.tabBarSwipeAllowedDirections(at: self.view.convert(point, to: self.newsNode.view))
    }

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
        self.title = self.presentationData.strings.News_Title
        self.tabBarItem.title = self.presentationData.strings.News_Title
        // A long press on the tab shows the "…" menu.
        self.tabBarItemContextActionType = .always
        let icon = UIImage(bundleImageName: "Chat List/Tabs/IconNews")?.withRenderingMode(.alwaysTemplate)
        self.tabBarItem.image = icon
        self.tabBarItem.selectedImage = icon
        if !self.presentationData.reduceMotion {
            self.tabBarItem.animationName = "TabNews"
            self.tabBarItem.animationOffset = CGPoint(x: 0.0, y: UIScreenPixel)
        }

        self.scrollToTop = { [weak self] in
            guard let self, self.isNodeLoaded else {
                return
            }
            self.newsNode.scrollToTop()
        }

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            guard let self else {
                return
            }
            if presentationData.theme !== self.presentationData.theme || presentationData.strings !== self.presentationData.strings {
                self.presentationData = presentationData
                self.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style
                self.title = presentationData.strings.News_Title
                self.tabBarItem.title = presentationData.strings.News_Title
                if self.isNodeLoaded {
                    self.newsNode.updatePresentationData(presentationData)
                }
            }
        })
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = NewsScreenNode(context: self.context, controller: self)
        self.newsNode.requestActivateSearch = { [weak self] in
            self?.activateSearch()
        }
        self.newsNode.requestDeactivateSearch = { [weak self] in
            self?.deactivateSearch(animated: true)
        }
        self.newsNode.openPostMenu = { [weak self] contentView, gesture, menu in
            self?.openPostMenu(contentView: contentView, gesture: gesture, menu: menu)
        }
        // Capped: the tab bar waits on `ready` with no limit of its own, and a cache read queued behind a long database
        // write must not hold the tap.
        self._ready.set(self.newsNode.ready
        |> filter { $0 }
        |> take(1)
        |> timeout(0.5, queue: .mainQueue(), alternate: .single(true)))
        self.displayNodeDidLoad()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.newsNode.containerLayoutUpdated(layout, navigationBarHeight: self.cleanNavigationHeight, transition: transition)
    }

    /// Loading News starts its feeds (`NewsScreenNode.init`): the tab bar does not load it ahead of a swipe, which loads it
    /// once it reaches it, as a tap does.
    override public var preloadsAsTabNeighbour: Bool {
        return false
    }

    /// In the window (between viewDidAppear and viewDidDisappear).
    private var isAppeared = false
    /// The node was told it appeared (`didAppear`), and is told once it disappears.
    private var nodeAppeared = false

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.isAppeared = true
        self.appearNodeIfShown()
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.isAppeared = false
        if self.nodeAppeared {
            self.nodeAppeared = false
            self.newsNode.didDisappear()
        }
    }

    /// News shows as itself once it is the selected tab. Beside the selected tab, as a swipe between tabs brings it in,
    /// it appears at the swipe's start while still mostly off screen: its reads, open refresh and feed events wait for
    /// the swipe to commit to it (`inFocusUpdated`), and a swipe that only peeks at it never starts them.
    private func appearNodeIfShown() {
        guard self.isAppeared, !self.nodeAppeared, self.isNodeLoaded else {
            return
        }
        if let tabBarController = self.parent as? TabBarController, tabBarController.currentController !== self {
            return
        }
        self.nodeAppeared = true
        self.newsNode.didAppear()
    }

    /// News is no longer the selected tab (`TabBarControllerImpl` takes it out): a timed action ends now.
    override public func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil && self.isNodeLoaded {
            self.newsNode.leftTab()
        }
    }

    /// The tab bar's focus (`TabBarControllerImpl`): out of it while the media viewer or the in-app browser covers News.
    override public func inFocusUpdated(isInFocus: Bool) {
        super.inFocusUpdated(isInFocus: isInFocus)
        if self.isNodeLoaded {
            // A swipe between tabs that committed to News makes it the selected tab here.
            self.appearNodeIfShown()
            self.newsNode.setCovered(!isInFocus)
        }
    }

    private func searchContentNode() -> NavigationBarSearchContentNode? {
        return self.newsNode.headerView.searchContentNode
    }

    private func activateSearch() {
        self.newsNode.activateSearch(placeholderNode: self.searchContentNode()?.placeholderNode)
        (self.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.5, curve: .spring))
        self.requestLayout(transition: .animated(duration: 0.5, curve: .spring))
    }

    private func deactivateSearch(animated: Bool) {
        self.newsNode.deactivateSearch(placeholderNode: self.searchContentNode()?.placeholderNode, animated: animated)
        (self.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.5, curve: .spring))
        self.requestLayout(transition: .animated(duration: 0.5, curve: .spring))
    }

    /// The "…" menu, on a long press of the tab bar's item: the header shows only the Compact / Expanded switch.
    override public func tabBarItemContextAction(sourceView: ContextExtractedContentContainingView, gesture: ContextGesture) {
        let contextController = makeContextController(presentationData: self.presentationData, source: .reference(NewsTabBarContextReferenceContentSource(controller: self, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(self.moreMenuItems()))), recognizer: nil, gesture: gesture)
        self.context.sharedContext.mainWindow?.presentInGlobalOverlay(contextController)
    }

    /// A post row's context menu: For you's votes, Show in Chat and Forward.
    private func openPostMenu(contentView: ContextExtractedContentContainingView, gesture: ContextGesture, menu: NewsPostMenu) {
        let strings = self.presentationData.strings
        var items: [ContextMenuItem] = []
        if menu.hasFeedbackActions {
            // The two assets' names are swapped (ThumbsDown draws a thumb up, ThumbsUp a thumb down); the chat's
            // transcription rating uses them the same way.
            items.append(.action(ContextMenuActionItem(text: strings.News_Swipe_Interesting, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ThumbsDown"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                menu.interesting()
            })))
            items.append(.action(ContextMenuActionItem(text: strings.News_Swipe_NotInterested, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ThumbsUp"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                // Feed2 Motion.afterMenu: the menu closes first.
                Queue.mainQueue().after(0.25, {
                    menu.notInterested()
                })
            })))
            items.append(.separator)
        }
        items.append(.action(ContextMenuActionItem(text: strings.MediaPlayer_ContextMenu_ShowInChat, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/GoToMessage"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            Queue.mainQueue().after(0.25, {
                menu.showInChat()
            })
        })))
        items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuForward, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            Queue.mainQueue().after(0.25, {
                menu.forward()
            })
        })))
        let contextController = makeContextController(presentationData: self.presentationData, source: .extracted(NewsPostContextExtractedContentSource(contentView: contentView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }

    /// The "…" menu's items: Reload, Mark all as read, and the Compact / Expanded choice.
    private func moreMenuItems() -> [ContextMenuItem] {
        let strings = self.presentationData.strings
        let displayMode = self.newsNode.displayMode
        var items: [ContextMenuItem] = [
            .action(ContextMenuActionItem(text: strings.News_ReloadFeed, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Reload"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                // Feed2 Motion.afterMenu: the menu closes first.
                Queue.mainQueue().after(0.25, {
                    self?.newsNode.reloadFeed()
                })
            })),
            .action(ContextMenuActionItem(text: strings.News_MarkAllAsRead, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadAll"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                self?.newsNode.markAllAsRead()
            })),
            .separator
        ]
        // Compact or expanded posts: the size icon on the left (`iconPosition: .left`), the current one checked on the
        // right, where the item draws its `additionalLeftIcon` despite the name (the rich-text editor's list items).
        for (mode, title, iconName) in [(NewsFeedDisplayMode.compact, strings.News_Display_Compact, "Chat/Context Menu/MediaSizeCollapse"), (NewsFeedDisplayMode.expanded, strings.News_Display_Expanded, "Chat/Context Menu/MediaSizeExpand")] {
            items.append(.action(ContextMenuActionItem(text: title, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor)
            }, additionalLeftIcon: { theme in
                return displayMode == mode ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
            }, iconPosition: .left, action: { [weak self] _, f in
                f(.default)
                // The rows morph once the menu is on its way out, so the two motions do not compete.
                Queue.mainQueue().after(0.25, {
                    self?.newsNode.setDisplayMode(mode)
                })
            })))
        }
        return items
    }
}

/// A post row's menu lifts the row's content out of the list, over the blurred screen (as the chat list's does).
private final class NewsPostContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = false
    let blurBackground: Bool = true

    private let contentView: ContextExtractedContentContainingView

    init(contentView: ContextExtractedContentContainingView) {
        self.contentView = contentView
    }

    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .view(self.contentView), contentAreaInScreenSpace: mainWindowScreenBounds)
    }

    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The tab bar item's menu stays by the item.
private final class NewsTabBarContextReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = true

    private let controller: ViewController
    private let sourceView: ContextExtractedContentContainingView

    init(controller: ViewController, sourceView: ContextExtractedContentContainingView) {
        self.controller = controller
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView.contentView, contentAreaInScreenSpace: mainWindowScreenBounds, actionsPosition: .top)
    }
}
