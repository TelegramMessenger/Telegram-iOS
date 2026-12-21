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
import UndoUI
import Pasteboard
import AdsInfoScreen
import AdsReportScreen
import NewsFeedSupport
import NewsFeedComponents

/// The News tab: For you and Added feeds under the chat list's header and search.
public final class NewsScreen: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
    /// The settings sheet's data, read before the sheet is pushed (`presentSettings`).
    private let settingsDataDisposable = MetaDisposable()
    private var isPreparingSettings = false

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

    /// The tab bar's swipe between tabs takes the feeds' horizontal swipes, both ways, but a For you row's edge zones and
    /// content with drags of its own (`NewsScreenNode.tabBarSwipeAllowedDirections`).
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
            // The text sizes too: the feed follows them (`NewsFeedTypography`), the lists' and the chats'.
            if presentationData.theme !== self.presentationData.theme || presentationData.strings !== self.presentationData.strings || presentationData.listsFontSize != self.presentationData.listsFontSize || presentationData.chatFontSize != self.presentationData.chatFontSize {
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
        self.settingsDataDisposable.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = NewsScreenNode(context: self.context, controller: self)
        self.newsNode.requestActivateSearch = { [weak self] in
            self?.activateSearch()
        }
        self.newsNode.requestDeactivateSearch = { [weak self] in
            self?.deactivateSearch(animated: true)
        }
        self.newsNode.openPostMenu = { [weak self] row, gesture, menu in
            self?.openPostMenu(row: row, gesture: gesture, menu: menu)
        }
        self.newsNode.openAdMenu = { [weak self] source, menu in
            self?.openAdMenu(source: source, menu: menu)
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

    /// In the window (between viewDidAppear and viewDidDisappear).
    private var isAppeared = false
    /// The post's or ad's context menu while it is open: its card's selection closes it to share or translate.
    private weak var currentPostMenu: ContextController?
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
            // A screen pushed over the tab bar (a channel opened from a post), rather than another tab selected: the
            // way back is a return, on which For you only offers a fresh feed.
            var pushedOver = false
            if let navigationController = self.navigationController as? NavigationController, let top = navigationController.viewControllers.last {
                pushedOver = top !== self && top !== self.parent
            }
            self.newsNode.didDisappear(pushedOver: pushedOver)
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

    /// A post row's context menu (the design of 2026-11-27): For you's Interesting and Not Interested side by side, then
    /// Share; Added's, Share only. A translated For you post adds Show Original (Show Translation once switched). Over
    /// the post's preview: a compact row's channel chat at the post, an expanded row's card.
    private func openPostMenu(row: NewsFeedPostComponent.View, gesture: ContextGesture, menu: NewsPostMenu) {
        let strings = self.presentationData.strings
        var items: [ContextMenuItem] = []
        if menu.hasFeedbackActions {
            items.append(.custom(NewsVoteContextItem(interestingTitle: strings.News_Swipe_Interesting, notInterestedTitle: strings.News_Swipe_NotInterested, interesting: {
                menu.interesting()
            }, notInterested: {
                // Feed2 Motion.afterMenu: the menu closes first.
                Queue.mainQueue().after(0.25, {
                    menu.notInterested()
                })
            }), false))
            items.append(.separator)
        }
        items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuShare, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            Queue.mainQueue().after(0.25, {
                menu.share()
            })
        })))
        if let translation = menu.translation {
            items.append(.action(ContextMenuActionItem(text: translation.isTranslated ? strings.Conversation_Translation_ShowOriginal : strings.News_Post_ShowTranslation, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Translate"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                // The row switches its text once the menu has closed over it.
                Queue.mainQueue().after(0.25, {
                    translation.toggle()
                })
            })))
        }

        let navigationController = self.navigationController as? NavigationController
        let source: ContextContentSource
        let previewChatController: ChatController?
        let previewCardController: NewsPostPreviewController?
        var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
        switch menu.preview {
        case let .chat(peer, messageId):
            // The chat list's preview of a search result: the chat at the message, read nothing until opened.
            let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .peer(id: peer.id), subject: .message(id: .id(messageId), highlight: nil, timecode: nil, setupReply: false), botStart: nil, mode: .standard(.previewing), params: nil)
            chatController.customNavigationController = navigationController
            chatController.canReadHistory.set(false)
            // A tap opens this chat itself (`animateFromPreviewing`), never through the navigation's parameters.
            chatController.opensFromNewsForYou = menu.isForYou
            // The post as its row shows it: translated, the chat too, for this visit (a tap opens this chat).
            chatController.translationVisit = menu.translationVisit
            chatController.dismissPreviewing = { animateIn in
                return dismissPreviewingImpl?(animateIn) ?? {}
            }
            previewChatController = chatController
            previewCardController = nil
            source = .controller(NewsPostPreviewContentSource(controller: chatController, sourceView: row, navigationController: navigationController, passthroughTouches: true))
        case let .card(component):
            previewChatController = nil
            // The menu's measured height: the votes' row and Share, or Share alone; an action more for the translation.
            let menuHeight: CGFloat = (menu.hasFeedbackActions ? 144.0 : 50.0) + (menu.translation != nil ? 44.0 : 0.0)
            let cardController = NewsPostPreviewController(component: component, maxHeight: self.previewCardMaxHeight(menuHeight: menuHeight))
            if let cardRead = menu.cardRead {
                cardController.onScroll = { geometry in
                    cardRead.update(geometry)
                }
                cardController.onUserActivity = {
                    cardRead.userActivity()
                }
            }
            previewCardController = cardController
            // The card takes touches: it scrolls, and its text can be selected.
            source = .controller(NewsPostPreviewContentSource(controller: cardController, sourceView: row, navigationController: navigationController, passthroughTouches: true))
        }
        let contextController = makeContextController(presentationData: self.presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.currentPostMenu = contextController
        // The row's press handed its avatar over for the press; no lifted content comes back to end it. The card's read
        // ends: the list reads its rows again, and the card, still animating out, reports nothing more.
        contextController.dismissed = { [weak row, weak previewCardController] in
            previewCardController?.onScroll = nil
            previewCardController?.onUserActivity = nil
            menu.cardRead?.update(nil)
            row?.contextMenuEnded()
        }
        dismissPreviewingImpl = { [weak self, weak contextController] animateIn in
            guard let self, let contextController else {
                return {}
            }
            if animateIn {
                // The preview tapped: the chat opens from it, and reads as any chat opened does.
                menu.openedFromPreview()
                previewChatController?.canReadHistory.set(true)
                contextController.statusBar.statusBarStyle = .Ignore
                contextController.animateDismissalIfNeeded()
                self.present(contextController, in: .window(.root))
                return {
                    contextController.dismissNow()
                }
            } else {
                contextController.dismiss()
            }
            return {}
        }
        self.presentInGlobalOverlay(contextController)
    }

    /// A sponsored post's menu (the design of 2026-11-27): Sponsor Info, then Copy, About This Ad and Report Ad, the
    /// chat's ad menu without Remove Ads. From the row, over the ad's card; from its "Ad ⋮", by the badge.
    private func openAdMenu(source menuSource: NewsFeedAdActions.MenuSource, menu: NewsAdMenu) {
        guard let attribute = menu.ad.attribute else {
            return
        }
        let context = self.context
        let presentationData = self.presentationData
        let strings = presentationData.strings
        let ad = menu.ad
        var items: [ContextMenuItem] = []
        if attribute.sponsorInfo != nil || attribute.additionalInfo != nil {
            items.append(.action(ContextMenuActionItem(text: strings.Chat_ContextMenu_AdSponsorInfo, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Channels"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] c, _ in
                var subItems: [ContextMenuItem] = []
                subItems.append(.action(ContextMenuActionItem(text: strings.Common_Back, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
                }, iconPosition: .left, action: { c, _ in
                    c?.popItems()
                })))
                subItems.append(.separator)
                for info in [attribute.sponsorInfo, attribute.additionalInfo].compactMap({ $0 }) {
                    subItems.append(.action(ContextMenuActionItem(text: info, textLayout: .multiline, textFont: .custom(font: Font.regular(floor(presentationData.listsFontSize.baseDisplaySize * 0.8)), height: nil, verticalOffset: nil), icon: { _ in
                        return nil
                    }, action: { c, _ in
                        c?.dismiss(completion: {
                            UIPasteboard.general.string = info
                            self?.presentToast(.copy(text: strings.Chat_ContextMenu_AdSponsorInfoCopied))
                        })
                    })))
                }
                c?.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
            })))
            items.append(.separator)
        }
        if !ad.message.text.isEmpty {
            items.append(.action(ContextMenuActionItem(text: strings.Conversation_ContextMenuCopy, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                storeMessageTextInPasteboard(ad.message.text, entities: ad.message.textEntitiesAttribute?.entities)
                Queue.mainQueue().after(0.2, {
                    self?.presentToast(.copy(text: strings.Conversation_MessageCopied))
                })
            })))
        }
        items.append(.action(ContextMenuActionItem(text: strings.Chat_ContextMenu_AboutAd, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Info"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, f in
            f(.dismissWithoutContent)
            let controller = AdsInfoScreen(context: context, mode: .feed, message: ad.message)
            controller.removeAd = { _ in
                menu.remove()
            }
            (self?.navigationController as? NavigationController)?.pushViewController(controller)
        })))
        if attribute.canReport {
            items.append(.action(ContextMenuActionItem(text: strings.Chat_ContextMenu_ReportAd, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Restrict"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                if ad.isDebugFixture {
                    // No server knows the fixture's ad: it is taken as reported.
                    menu.remove()
                    self?.presentToast(.info(title: nil, text: strings.ReportAd_Reported, timeout: nil, customUndoText: nil))
                    return
                }
                let _ = (context.engine.messages.reportAdMessage(opaqueId: attribute.opaqueId, option: nil)
                |> deliverOnMainQueue).start(next: { [weak self] result in
                    switch result {
                    case let .options(title, options):
                        (self?.navigationController as? NavigationController)?.pushViewController(AdsReportScreen(context: context, opaqueId: attribute.opaqueId, title: title, options: options, completed: {
                            menu.remove()
                        }))
                    case .reported, .adsHidden:
                        menu.remove()
                    }
                })
            })))
        }

        let source: ContextContentSource
        let gesture: ContextGesture?
        let row: NewsFeedPostComponent.View?
        switch menuSource {
        case let .row(rowView, rowGesture):
            row = rowView
            gesture = rowGesture
            source = .controller(NewsPostPreviewContentSource(controller: NewsPostPreviewController(component: menu.card, maxHeight: self.previewCardMaxHeight(menuHeight: 50.0 * CGFloat(items.count))), sourceView: rowView, navigationController: self.navigationController as? NavigationController, passthroughTouches: true))
        case let .badge(view):
            row = nil
            gesture = nil
            source = .reference(NewsAdBadgeReferenceContentSource(sourceView: view))
        }
        let contextController = makeContextController(presentationData: presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.currentPostMenu = contextController
        contextController.dismissed = { [weak row] in
            row?.contextMenuEnded()
        }
        self.presentInGlobalOverlay(contextController)
    }

    /// Closes the post's or ad's menu, if one is open, then runs `f`: a card's selection shares and translates over
    /// the feed, as a chat's does over the chat.
    func dismissPostMenu(then f: @escaping () -> Void) {
        if let menu = self.currentPostMenu {
            self.currentPostMenu = nil
            menu.dismiss(completion: f)
        } else {
            f()
        }
    }

    /// How tall a preview card may be above a menu about `menuHeight` tall: the context menu's room (the status bar and
    /// 8 pt above, 7 pt to the menu, 10 pt and the home indicator below), so a long post scrolls in its card rather
    /// than pushing its menu off the screen.
    private func previewCardMaxHeight(menuHeight: CGFloat) -> CGFloat {
        // The menu is laid out over the window, not this screen's layout (under the tab bar it has no top inset and the tab
        // bar's bottom one): the card 8 pt under the window's safe area, as the design has it, 10 pt (the glass menu's
        // spacing) to the menu, and the menu as far above the screen's foot as the context menu keeps it: 10 pt over the
        // on-screen navigation's height (the window layout's bottom inset, 20 pt on a phone with a home indicator).
        guard let window = self.view.window, let layout = self.currentlyAppliedLayout else {
            return 460.0
        }
        let isLandscape = layout.size.width > layout.size.height
        let top = window.safeAreaInsets.top + 8.0
        let bottom = 10.0 + (layout.deviceMetrics.onScreenNavigationHeight(inLandscape: isLandscape, systemOnScreenNavigationHeight: nil) ?? 0.0)
        return max(200.0, window.bounds.height - top - 10.0 - menuHeight - bottom)
    }

    /// A News language picker (`newsTranslationLanguagePicker`), as a modal sheet over News.
    func presentTranslationLanguagePicker(mode: NewsTranslationLanguagePickerMode) {
        (self.navigationController as? NavigationController)?.pushViewController(newsTranslationLanguagePicker(context: self.context, mode: mode))
    }

    /// The News Settings sheet (the header's settings key), pushed as a modal sheet over News, which takes the focus: News'
    /// reads end until it closes. Its pickers are pushed over it; `save` gets the sections changed as it closes.
    /// The sheet is pushed once the device's values it shows are read (a few milliseconds): it slides in by the height
    /// of its first layout. A tap while they are read does nothing.
    /// `channelUnhidden`: the sheet's Unhide was taken.
    func presentSettings(channelUnhidden: @escaping (EnginePeer.Id) -> Void, save: @escaping (NewsSettingsChanges, EngineFeedSettings?) -> Void) {
        guard !self.isPreparingSettings else {
            return
        }
        self.isPreparingSettings = true
        self.settingsDataDisposable.set((newsSettingsSheetData(context: self.context)
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else {
                return
            }
            self.isPreparingSettings = false
            let screen = NewsSettingsScreen(context: self.context, initialData: data, openLanguagePicker: { [weak self] mode in
                self?.presentTranslationLanguagePicker(mode: mode)
            }, presentToast: { [weak self] content in
                self?.presentToast(content)
            }, channelUnhidden: channelUnhidden, completion: save)
            (self.navigationController as? NavigationController)?.pushViewController(screen)
        }))
    }

    /// A toast over the window: the menus' confirmations, and the feed's errors (`NewsScreenNode`).
    func presentToast(_ content: UndoOverlayContent) {
        self.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: false, action: { _ in
            return false
        }), in: .window(.root))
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
