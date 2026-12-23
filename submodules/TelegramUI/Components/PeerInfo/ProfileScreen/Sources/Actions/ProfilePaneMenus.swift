import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ContextUI
import CalendarMessageScreen
import TooltipUI
import PeerInfoPaneNode
import PeerInfoVisualMediaPaneNode
import PeerInfoCommon
import ProfileModel

/// The bar keys' menus and the media calendar (report K §2.1, §3.2–§3.3): Media's More (zoom, calendar, content), Gifts'
/// Sort (sorting, filters, a collection's link), the calendar with its day previews, and the fast-scrolling tooltip.
/// Today's `PeerInfoScreenNode` members, ported over the environment; the menus' items are `ProfileBarMenus`.
final class ProfilePaneMenus: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let messageActions: ProfileMessageActions
    private let messageHandler: ProfileMessageHandler
    /// Weak: the router holds this handler, and the presenter holds the router; the screen owns all three.
    private weak var menuPresenter: ProfileMenuPresenter?
    /// Today's `mediaGalleryContextMenu`: the open bar menu, closed when the tab scrolls.
    private weak var barMenu: ContextControllerProtocol?
    private weak var calendarScreen: CalendarMessageScreen?
    /// Media More's entries redraw after a zoom (the pane has no signal of its own for it).
    private let zoomGeneration = ValuePromise<Int>(0, ignoreRepeated: false)
    private var zoomGenerationValue = 0
    /// A zoom from the menu settles by moving the grid, which the tab reports as a scroll (`MediaGridView.completeZoom`,
    /// 0.35 s after the tap): until then the menu stays open, as Zoom's items mean it to.
    private var ignoresTabScrollsUntil: CFTimeInterval = 0.0
    /// The gifts filter the open Sort menu shows, which its toggles start from (the context's whole value).
    private var currentGiftFilter: ProfileGiftsContext.Filters?

    init(environment: ProfileActionEnvironment, messageActions: ProfileMessageActions, messageHandler: ProfileMessageHandler, menuPresenter: ProfileMenuPresenter) {
        self.environment = environment
        self.messageActions = messageActions
        self.messageHandler = messageHandler
        self.menuPresenter = menuPresenter
    }

    private var context: AccountContext {
        return self.environment.context
    }

    private var currentPaneNode: PeerInfoPaneNode? {
        return self.environment.paneContainer?.currentPane?.node
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .openMediaMoreMenu:
            if case let .barKey(view, gesture) = source {
                self.openMediaMoreMenu(sourceView: view, gesture: gesture)
            }
        case .openGiftsSortMenu:
            if case let .barKey(view, gesture) = source {
                self.openGiftsSortMenu(sourceView: view, gesture: gesture)
            }
        case let .zoomMedia(isZoomIn):
            guard let pane = self.currentPaneNode as? PeerInfoVisualMediaPane, pane.canZoom(isZoomIn: isZoomIn) else {
                return true
            }
            self.ignoresTabScrollsUntil = CACurrentMediaTime() + 0.5
            pane.zoom(isZoomIn: isZoomIn)
            self.zoomGenerationValue += 1
            self.zoomGeneration.set(self.zoomGenerationValue)
            // The grid's level (which its zoom limits read) changes when the zoom settles: redraw the items then too.
            Queue.mainQueue().after(0.45) { [weak self] in
                guard let self else {
                    return
                }
                self.zoomGenerationValue += 1
                self.zoomGeneration.set(self.zoomGenerationValue)
            }
        case let .showMediaContent(content):
            guard let pane = self.currentPaneNode as? PeerInfoVisualMediaPane else {
                return true
            }
            let contentType: PeerInfoVisualMediaPaneNode.ContentType
            switch content {
            case .photoOrVideo:
                contentType = .photoOrVideo
            case .photo:
                contentType = .photo
            case .video:
                contentType = .video
            }
            pane.updateContentType(contentType: contentType)
        case .openMediaCalendar:
            self.openMediaCalendar()
        case let .viewCalendarDayInChat(message):
            self.viewCalendarDayInChat(id: message.messageId)
        case let .sortGifts(byValue):
            (self.currentPaneNode as? PeerInfoGiftsPaneNode)?.giftsContext.updateSorting(byValue ? .value : .date)
        case let .toggleGiftFilter(filter, only):
            self.toggleGiftFilter(filter, only: only)
        case let .openPreviewedChat(peerId):
            self.messageHandler.openPeer(peerId: EnginePeer.Id(peerId), navigation: .default)
        case .createGiftCollection:
            (self.currentPaneNode as? PeerInfoGiftsPaneNode)?.createCollection()
        case let .addGiftsToCollection(id):
            (self.currentPaneNode as? PeerInfoGiftsPaneNode)?.addGiftsToCollection(id: id)
        case .reorderGifts:
            (self.currentPaneNode as? PeerInfoGiftsPaneNode)?.beginReordering()
        case .shareStoryAlbum:
            (self.currentPaneNode as? PeerInfoStoryPaneNode)?.shareCurrentFolder()
        case .reorderStories:
            (self.currentPaneNode as? PeerInfoStoryPaneNode)?.beginReordering()
        case .deleteStoryAlbum:
            (self.currentPaneNode as? PeerInfoStoryPaneNode)?.presentDeleteCurrentStoryFolder()
        case let .deleteGiftCollection(id):
            (self.currentPaneNode as? PeerInfoGiftsPaneNode)?.deleteCollection(id: id)
        default:
            return false
        }
        return true
    }

    /// Today's `paneDidScroll`: a bar menu closes when the tab under it scrolls.
    func dismissBarMenu() {
        if CACurrentMediaTime() < self.ignoresTabScrollsUntil {
            return
        }
        if let barMenu = self.barMenu {
            self.barMenu = nil
            barMenu.dismiss(completion: nil)
        }
    }

    // MARK: - Media More (K §3.2)

    private func openMediaMoreMenu(sourceView: UIView, gesture: ContextGesture?) {
        // Saved Messages' Chats tab: View as Chats / Messages (today's `openSavedMessagesMoreMenu`, PIS:2163-2170; slice 7a).
        if self.environment.paneContainer?.currentPaneKey == .savedMessagesChats, let controller = self.environment.controller {
            let menuSourceView = controller.navigationBar?.navigationButtonContextContainer(sourceView: sourceView) ?? sourceView
            PeerInfoChatMenus.openSavedMessagesMoreMenu(context: self.context, sourceController: controller, isViewingAsTopics: true, sourceView: menuSourceView, gesture: gesture)
            return
        }
        if let pane = self.currentPaneNode as? PeerInfoStoryPaneNode, case .botPreview = pane.scope {
            self.openBotPreviewsMenu(pane: pane, sourceView: sourceView, gesture: gesture)
            return
        }
        // The account's own stories (today's PMG:136-210, 7b review I3): Add Stories, an album's Share and Delete Album,
        // Reorder.
        if let pane = self.currentPaneNode as? PeerInfoStoryPaneNode, case .peer = pane.scope {
            guard let controller = self.environment.controller, case let .user(user) = self.environment.data?.peer, user.id == self.context.account.peerId else {
                return
            }
            let entries = profileOwnStoriesMenu(hasAlbum: pane.currentStoryFolder != nil, canReorder: pane.canReorder())
            self.barMenu = self.menuPresenter?.present(.single(entries), tip: nil, anchor: .barButton(sourceView), gesture: gesture, overlay: .controller, passthroughTouchEvent: self.barMenuPassthrough(controller: controller), dismissed: {})
            return
        }
        guard let controller = self.environment.controller, let pane = self.currentPaneNode as? PeerInfoVisualMediaPane else {
            return
        }
        // Count the chat the tab lists, which is not the profile's own when it was opened from a channel's direct
        // messages.
        let listedChatLocation = controller.sharedMediaChatLocation.chatLocation
        guard let listedPeerId = listedChatLocation.peerId else {
            return
        }
        let counts = self.context.engine.data.get(EngineDataMap([
            TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: listedPeerId, threadId: listedChatLocation.threadId, tag: .photo),
            TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: listedPeerId, threadId: listedChatLocation.threadId, tag: .video)
        ]))
        |> map { messageCounts -> (photos: Int, videos: Int) in
            var photos = 0
            var videos = 0
            for (key, count) in messageCounts {
                if key.tag == .photo {
                    photos = count ?? 0
                } else if key.tag == .video {
                    videos = count ?? 0
                }
            }
            return (photos, videos)
        }
        let entries = combineLatest(queue: Queue.mainQueue(), counts, self.zoomGeneration.get())
        |> map { [weak pane] counts, _ -> [ProfileMenuEntry] in
            guard let pane else {
                return []
            }
            let content: ProfileMediaContent
            switch pane.contentType {
            case .photo:
                content = .photo
            case .video:
                content = .video
            default:
                content = .photoOrVideo
            }
            return profileMediaMoreMenu(ProfileMediaMoreMenuInput(canZoomIn: pane.canZoom(isZoomIn: true), canZoomOut: pane.canZoom(isZoomIn: false), hasCalendar: pane.calendarSource != nil, photoCount: counts.photos, videoCount: counts.videos, content: content))
        }
        self.barMenu = self.menuPresenter?.present(entries, tip: nil, anchor: .barButton(sourceView), gesture: gesture, overlay: .controller, passthroughTouchEvent: self.barMenuPassthrough(controller: controller), dismissed: {})
    }

    /// Today's: a touch on a media or stories tab dismisses the menu and reaches the tab, whose taps pause briefly; any
    /// other touch only dismisses it.
    private func barMenuPassthrough(controller: ProfileScreen) -> (UIView, CGPoint) -> ContextControllerHandledTouchEvent {
        return { [weak controller] sourceView, point in
            guard let controller else {
                return .ignore
            }
            let localPoint = controller.view.convert(sourceView.convert(point, to: nil), from: nil)
            guard let localResult = controller.view.hitTest(localPoint, with: nil) else {
                return .dismiss(consume: true, result: nil)
            }
            var testView: UIView? = localResult
            while let testViewValue = testView {
                if let node = testViewValue.asyncdisplaykit_node as? PeerInfoVisualMediaPane {
                    node.brieflyDisableTouchActions()
                    return .dismiss(consume: false, result: nil)
                } else if let node = testViewValue.asyncdisplaykit_node as? PeerInfoStoryPaneNode {
                    node.brieflyDisableTouchActions()
                    return .dismiss(consume: false, result: nil)
                }
                testView = testViewValue.superview
            }
            return .dismiss(consume: true, result: nil)
        }
    }

    // MARK: - An own bot's previews (slice 4b)

    /// Today's `displayMediaGalleryContextMenu` for the previews tab (`PeerInfoScreenDisplayMediaGalleryContextMenu.swift:36-105`):
    /// only for a bot the account owns; the items as the tab reads now.
    private func openBotPreviewsMenu(pane: PeerInfoStoryPaneNode, sourceView: UIView, gesture: ContextGesture?) {
        guard let controller = self.environment.controller, case let .user(user) = self.environment.data?.peer, user.botInfo?.flags.contains(.canEdit) == true else {
            return
        }
        let entries = profileBotPreviewsMenu(canAddMore: pane.canAddMoreBotPreviews(), canReorder: pane.canReorder(), languageName: pane.currentBotPreviewLanguage?.name)
        self.barMenu = self.menuPresenter?.present(.single(entries), tip: nil, anchor: .barButton(sourceView), gesture: gesture, overlay: .controller, passthroughTouchEvent: self.barMenuPassthrough(controller: controller), dismissed: {})
    }

    // MARK: - The calendar (K §2.1)

    private func openMediaCalendar() {
        // Not twice while one is on the stack; one that has left it may still be alive (held past its close) and must not
        // block the next open. Its `navigationController` outlives a pop (Display never clears it), so the stack decides.
        if let calendarScreen = self.calendarScreen, let navigationController = calendarScreen.navigationController as? NavigationController, navigationController.viewControllers.contains(where: { $0 === calendarScreen }) {
            return
        }
        guard let pane = self.currentPaneNode as? PeerInfoVisualMediaPane, let calendarSource = pane.calendarSource else {
            return
        }
        // The grid has no top item while it is empty or loading; the calendar then opens at the current date.
        let initialTimestamp = pane.currentTopTimestamp() ?? Int32(Date().timeIntervalSince1970)
        let calendarScreen = CalendarMessageScreen(
            context: self.context,
            peerId: self.environment.chatPeerId,
            calendarSource: calendarSource,
            initialTimestamp: initialTimestamp,
            enableMessageRangeDeletion: false,
            canNavigateToEmptyDays: false,
            navigateToDay: { [weak self] c, index, _ in
                if let pane = self?.currentPaneNode as? PeerInfoVisualMediaPane {
                    pane.scrollToItem(index: index)
                }
                c.dismiss()
            },
            previewDay: { [weak self] _, index, sourceNode, sourceRect, gesture in
                guard let self, let index else {
                    return
                }
                let context = self.context
                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: self.environment.chatPeerId), subject: .message(id: .id(index.id), highlight: nil, timecode: nil, setupReply: false), botStart: nil, mode: .standard(.previewing), params: nil)
                chatController.canReadHistory.set(false)
                let entries: [ProfileMenuEntry] = [.item(ProfileMenuItem(kind: .viewDayInChat, action: .viewCalendarDayInChat(ProfileMessageRef(index.id))))]
                self.menuPresenter?.present(.single(entries), tip: nil, anchor: .preview(controller: chatController, sourceView: sourceNode.view, sourceRect: sourceRect, passthroughTouches: true), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {})
            }
        )
        self.calendarScreen = calendarScreen
        self.environment.push(calendarScreen)
    }

    /// A day's View in Chat: the calendar closes and the chat opens at the message, going back to an open copy.
    private func viewCalendarDayInChat(id: EngineMessage.Id) {
        self.calendarScreen?.dismiss(completion: nil)
        // The calendar has only the day's message index; the message tells which topic of a forum it is in.
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] message in
            guard let self else {
                return
            }
            let destination: PeerInfoMessageChatDestination
            if let message, let messageDestination = self.messageActions.sharedMediaMessageChatDestination(message: message) {
                destination = messageDestination
            } else if let peer = self.environment.data?.chatPeer {
                destination = .peer(peer)
            } else {
                return
            }
            self.messageActions.openSharedMediaChat(destination: destination, messageId: id, navigation: .returnToExisting)
        })
    }

    /// Today's `displaySharedMediaFastScrollingTooltip`: at the bar's More key.
    func displayFastScrollingTooltip() {
        guard let controller = self.environment.controller, let buttonView = controller.barKeys.view(for: .more) else {
            return
        }
        let buttonFrame = buttonView.convert(buttonView.bounds, to: controller.view)
        controller.present(TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.environment.presentationData.strings.SharedMedia_CalendarTooltip), style: .default, icon: .none, location: .point(buttonFrame.insetBy(dx: 0.0, dy: 5.0), .top), shouldDismissOnTouch: { _, _ in
            return .dismiss(consume: false)
        }), in: .current)
    }

    // MARK: - Chat previews (K §2.3, N §4e)

    /// A tab row's long press (today's `openPeerContextAction`): the chat's preview with Open, and Join for a recommended
    /// channel (slice 6b, N §4e).
    func openChatPreview(peer: EnginePeer, isRecommended: Bool, node: ASDisplayNode, gesture: ContextGesture?) {
        let context = self.context
        let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peer.id), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
        chatController.canReadHistory.set(false)
        var isChannel = false
        if case .channel = peer {
            isChannel = true
        }
        let entries = profileChatPreviewMenu(peerId: peer.id.toInt64(), isRecommended: isRecommended, isChannel: isChannel)
        self.menuPresenter?.present(.single(entries), tip: nil, anchor: .preview(controller: chatController, sourceView: node.view, sourceRect: nil, passthroughTouches: true), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {})
    }

    // MARK: - Gifts Sort (K §3.3)

    private func openGiftsSortMenu(sourceView: UIView, gesture: ContextGesture?) {
        guard let pane = self.currentPaneNode as? PeerInfoGiftsPaneNode, let data = self.environment.data else {
            return
        }
        let giftsContext = pane.giftsContext
        // Another user's collection is shared by its owner's username.
        var shareCollectionLink: String?
        if let collectionId = giftsContext.collectionId, let addressName = data.peer?.addressName, !addressName.isEmpty {
            shareCollectionLink = "https://t.me/\(addressName)/c/\(collectionId)"
        }
        let isInAll: Bool
        var collectionId: Int32?
        switch pane.currentCollection {
        case .all:
            isInAll = true
        case let .collection(id):
            isInAll = false
            collectionId = id
        default:
            isInAll = false
        }
        // Today's "visibility" (PGM:27-32): a channel's owner or poster, or the account's own gifts.
        var canManage = false
        if case let .channel(channel) = data.peer, channel.hasPermission(.sendSomething) {
            canManage = true
        } else if data.peer?.id == self.context.account.peerId {
            canManage = true
        }
        let isCollection = giftsContext.collectionId != nil
        let menuState: Signal<(ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting, Bool), NoError> = giftsContext.state
        |> map { state -> (ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting, Bool) in
            // Reorder: pinned gifts, or a collection (PGM:37-47).
            return (state.filter, state.sorting, state.gifts.contains(where: { $0.pinnedToTop }) || isCollection)
        }
        |> distinctUntilChanged(isEqual: { (lhs: (ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting, Bool), rhs: (ProfileGiftsContext.Filters, ProfileGiftsContext.Sorting, Bool)) -> Bool in
            return lhs.0 == rhs.0 && lhs.1 == rhs.1 && lhs.2 == rhs.2
        })
        let entries: Signal<[ProfileMenuEntry], NoError> = menuState
        |> deliverOnMainQueue
        |> map { [weak self] (filter: ProfileGiftsContext.Filters, sorting: ProfileGiftsContext.Sorting, canReorder: Bool) -> [ProfileMenuEntry] in
            self?.currentGiftFilter = filter
            return profileGiftsSortMenu(shareCollectionLink: shareCollectionLink, isSortedByValue: sorting == .value, isInAll: isInAll, filters: profileGiftFilters(filter), canManage: canManage, collectionId: collectionId, canReorder: canReorder)
        }
        // A touch outside the menu only dismisses it, on the bar too: the key does not open the menu again.
        self.barMenu = self.menuPresenter?.present(entries, tip: nil, anchor: .barButton(sourceView), gesture: gesture, overlay: .controller, passthroughTouchEvent: { _, _ in
            return .dismiss(consume: true, result: nil)
        }, dismissed: {})
    }

    private func toggleGiftFilter(_ filter: ProfileGiftFilter, only: Bool) {
        guard let pane = self.currentPaneNode as? PeerInfoGiftsPaneNode, let current = self.currentGiftFilter else {
            return
        }
        let updated = profileGiftFilters(profileGiftFilters(current), toggling: filter, only: only)
        // Keep any bits of the context's filter the menu does not show.
        var value = current
        for (option, profileFilter) in profileGiftFilterOptions {
            if updated.contains(profileFilter) {
                value.insert(option)
            } else {
                value.remove(option)
            }
        }
        pane.giftsContext.updateFilter(value)
    }
}

/// The gifts context's filter bits the menu shows.
private let profileGiftFilterOptions: [(ProfileGiftsContext.Filters, ProfileGiftFilter)] = [
    (.unlimited, .unlimited),
    (.limitedNonUpgradable, .limited),
    (.limitedUpgradable, .upgradable),
    (.unique, .unique),
    (.displayed, .displayed),
    (.hidden, .hidden)
]

private func profileGiftFilters(_ filter: ProfileGiftsContext.Filters) -> Set<ProfileGiftFilter> {
    var result = Set<ProfileGiftFilter>()
    for (option, profileFilter) in profileGiftFilterOptions where filter.contains(option) {
        result.insert(profileFilter)
    }
    return result
}
