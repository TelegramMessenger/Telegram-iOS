import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import ChatListV2Model
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import UndoUI
import TooltipUI
import PresentationDataUtils
import OverlayStatusController
import ChatListUI
import ChatListHeaderComponent
import StoryContainerScreen
import TelegramNotices
import PremiumUI
import PeerInfoStoryGridScreen
import TelegramUIPreferences
import TelegramStringFormatting

// Stories (reference 6.2), copied from `ChatListControllerImpl`: the strip's actions (CLC:3053-3396), the camera
// (`openStoryCamera` CLC:2845-2997, `displayContinueLiveStream`, `storyCameraTransitionOut`), opening stories
// (`openStories` CLC:4263-4439, `openStoriesFromNotification` CLC:4200-4257) and `scrollToStories`.
extension ChatListV2Screen {
    /// The story subscriptions (CLC:1979-2167): the strip's (the archive's hidden ones in the archive), their media
    /// preloaded, the archive row's ring from the hidden ones (root), upload progress and pending stories. The root
    /// is ready with the first subscriptions.
    func setupStories() {
        guard case .chatList = self.location, !self.previewing, self.context.supportContext == nil else {
            self.storiesReady.set(true)
            return
        }
        let context = self.context
        let isArchive = self.location == .chatList(groupId: .archive)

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
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> map { setting, peer -> Bool in
            let isPremium = peer?.isPremium ?? false
            return setting && isPremium
        }
        |> distinctUntilChanged
        self.preloadStorySubscriptionsDisposable = (combineLatest(queue: .mainQueue(),
            context.engine.messages.preloadStorySubscriptions(isHidden: isArchive, preferHighQuality: preferHighQualityStories),
            context.accountAutomaticMediaDownloadSettings,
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
            var validIds: [EngineMedia.Id] = []
            for (_, info) in resources.sorted(by: { $0.value.priority < $1.value.priority }) {
                if let mediaId = info.media.id {
                    validIds.append(mediaId)
                    if self.preloadStoryResourceDisposables[mediaId] == nil {
                        self.preloadStoryResourceDisposables[mediaId] = preloadStoryMedia(context: self.context, info: info).startStrict()
                    }
                }
            }
            var removeIds: [EngineMedia.Id] = []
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

        self.storySubscriptionsDisposable = (context.engine.messages.storySubscriptions(isHidden: isArchive)
        |> deliverOnMainQueue).startStrict(next: { [weak self] storySubscriptions in
            guard let self else {
                return
            }
            self.shared.rawStorySubscriptions = storySubscriptions
            self.applyStorySubscriptions(storySubscriptions)
            self.shared.onStoriesUpdated?(self.didAppearOnce ? ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)) : .immediate)
            if !self.shared.storiesShown {
                self.componentView?.storiesVanished()
            }
            self.storiesReady.set(true)
            Queue.mainQueue().after(1.0, { [weak self] in
                self?.maybeDisplayStoryTooltip()
            })
        })
        self.storyProgressDisposable = (context.engine.messages.allStoriesUploadProgress()
        |> deliverOnMainQueue).startStrict(next: { [weak self] progress in
            guard let self else {
                return
            }
            self.shared.storyUploadProgress = progress.mapValues {
                max(0.027, min(0.99, $0))
            }
            self.componentView?.headerHost?.headerView?.updateStoryUploadProgress(storyUploadProgress: self.shared.storyUploadProgress)
        })

        if case .chatList(.root) = self.location {
            self.storyArchiveSubscriptionsDisposable = (context.engine.messages.storySubscriptions(isHidden: true)
            |> deliverOnMainQueue).startStrict(next: { [weak self] rawStoryArchiveSubscriptions in
                guard let self else {
                    return
                }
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
                // The archive row is All Chats' (`isMainTab`).
                self.shared.rootPageData.interactionHost.updateState { state in
                    var state = state
                    state.archiveStoryState = archiveStoryState
                    return state
                }
                self.hasPendingStoriesPromise.set(rawStoryArchiveSubscriptions.accountItem?.hasPending ?? false)
            })
        }
    }

    /// The stories strip's actions (CLC:3053-3396): the compose avatar opens the camera, an avatar its stories (or the
    /// camera for one's own without stories), a long press the peer's story menu. Set on each layout, as the old screen
    /// sets them.
    func setupStoryActions() {
        guard case .chatList = self.location, let componentView = self.chatListHeaderView() else {
            return
        }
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
                self.componentView?.scrollToStories(animated: true)
                return
            }

            if peer.id == self.context.account.peerId {
                if let rawStorySubscriptions = self.shared.rawStorySubscriptions {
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
                                let context = self.context
                                let parentController: ViewController? = self
                                Task { @MainActor [weak parentController] in
                                    context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: parentController, push: { controller in
                                        (parentController?.navigationController as? NavigationController)?.pushViewController(controller)
                                    })
                                }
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

                let controller = makeContextController(presentationData: self.presentationData, source: .extracted(ChatListV2HeaderBarContextExtractedContentSource(controller: self, sourceNode: sourceNode, sourceView: nil, keepInPlace: false)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
                self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
            })
        }
    }


    func openStoryCamera(fromList: Bool, gesturePullOffset: CGFloat? = nil, sourceView: UIView? = nil) {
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
        if let rawStorySubscriptions = self.shared.rawStorySubscriptions, let accountItem = rawStorySubscriptions.accountItem {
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

    /// The strip's subscriptions in their order (CLC:2056-2079): the fixed order's peers first while stories are viewed.
    /// The strip shows them only when there is something to show; the chat lists always pass a value, since the strip
    /// draws their title.
    func applyStorySubscriptions(_ raw: EngineStorySubscriptions) {
        let isArchive = self.location == .chatList(groupId: .archive)
        let orderedIds = chatListV2OrderedStoryPeers(raw: raw.items.map(\.peer.id), fixed: self.shared.fixedStoryOrder, keepsFixedOrder: self.shared.shouldFixStoryOrder)
        var items: [EngineStorySubscriptions.Item] = []
        for id in orderedIds {
            if let item = raw.items.first(where: { $0.peer.id == id }) {
                items.append(item)
            }
        }
        let ordered = EngineStorySubscriptions(accountItem: raw.accountItem, items: items, hasMoreToken: raw.hasMoreToken)
        self.shared.fixedStoryOrder = items.map(\.peer.id)
        if shouldDisplayStoriesInChatListHeader(storySubscriptions: raw, isHidden: isArchive) {
            self.shared.storySubscriptions = ordered
            self.shared.storiesShown = true
        } else {
            self.shared.storySubscriptions = EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil)
            self.shared.storiesShown = false
        }
    }

    /// The header's strip may reorder again (CLC:766-788): the server's order, crossfading the peers.
    func allowAutomaticOrder() {
        if !self.shared.shouldFixStoryOrder {
            return
        }
        self.shared.shouldFixStoryOrder = false
        self.shared.fixedStoryOrder = self.shared.rawStorySubscriptions?.items.map(\.peer.id) ?? []
        guard let raw = self.shared.rawStorySubscriptions else {
            return
        }
        let previous = self.shared.storySubscriptions
        self.applyStorySubscriptions(raw)
        if previous != self.shared.storySubscriptions {
            // Not inside the header's own pass.
            DispatchQueue.main.async { [weak self] in
                self?.shared.onStoriesUpdated?(ComponentTransition.immediate.withUserData(ChatListNavigationBar.AnimationHint(
                    disableStoriesAnimations: false,
                    crossfadeStoryPeers: true
                )))
            }
        }
    }

    // The first folder's rightward drag opens the story camera and the camera follows the finger (CLC:6656-6703).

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
            coordinator = rootController.openStoryCamera(mode: .photo, customTarget: nil, resumeLiveStream: false, transitionIn: nil, transitionedIn: {}, transitionOut: self.storyCameraTransitionOut())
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

    /// The stories' one-time tooltip under the title (CLC:2169-2232): on the root, with stories, the strip closed, the
    /// title not showing activity. (DEBUG builds do not record it as shown, as the old screen.)
    func maybeDisplayStoryTooltip() {
        if let chatListTitle = self.headerModel?.chatListTitle, chatListTitle.activity {
            return
        }
        if self.displayedStoriesTooltip {
            return
        }
        if case .chatList(groupId: .root) = self.location, let orderedStorySubscriptions = self.shared.storySubscriptions, !orderedStorySubscriptions.items.isEmpty {
            let _ = (ApplicationSpecificNotice.displayChatListStoriesTooltip(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] didDisplay in
                guard let self else {
                    return
                }
                if didDisplay {
                    return
                }
                if let navigationBarView = self.componentView?.headerHost?.headerView, !navigationBarView.storiesUnlocked, !self.displayedStoriesTooltip {
                    if let storyPeerListView = self.chatListHeaderView()?.storyPeerListView(), let (anchorView, anchorRect) = storyPeerListView.anchorForTooltip() {
                        self.displayedStoriesTooltip = true

                        let absoluteFrame = anchorView.convert(anchorRect, to: self.view)

                        let itemList = orderedStorySubscriptions.items.prefix(3).map(\.peer.compactDisplayTitle)
                        var itemListString: String = itemList.joined(separator: ", ")
                        let listFormatter = ListFormatter()
                        listFormatter.locale = localeWithStrings(self.presentationData.strings)
                        if let value = listFormatter.string(from: itemList) {
                            itemListString = value
                        }

                        let text: String = self.presentationData.strings.ChatList_StoryFeedTooltipUsers(itemListString).string

                        let tooltipScreen = TooltipScreen(
                            account: self.context.account,
                            sharedContext: self.context.sharedContext,
                            text: .markdown(text: text),
                            balancedTextLayout: true,
                            style: .default,
                            location: TooltipScreen.Location.point(self.view.convert(absoluteFrame.insetBy(dx: 0.0, dy: 0.0).offsetBy(dx: 0.0, dy: 4.0), to: nil).offsetBy(dx: 1.0, dy: 2.0), .top), displayDuration: .infinite, shouldDismissOnTouch: { _, _ in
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

    public func openStories(peerId: EnginePeer.Id) {
        self.openStories(peerId: peerId, completion: { _ in })
    }

    public func openStories(peerId: EnginePeer.Id, completion: @escaping (StoryContainerScreen) -> Void = { _ in }) {
        // Opened from the expanded strip, the strip keeps its order while the stories are viewed (CLC:4264-4268).
        if self.componentView?.headerHost?.headerView?.storiesUnlocked == true {
            self.shared.shouldFixStoryOrder = true
        }

        if peerId != self.context.account.peerId {
            if let navigationBarView = self.componentView?.headerHost?.headerView {
                if navigationBarView.storiesUnlocked {
                    if let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView() {
                        let _ = storyPeerListView

                        var initialOrder: [EnginePeer.Id] = []
                        if let orderedStorySubscriptions = self.shared.storySubscriptions {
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
                                if let navigationBarView = self.componentView?.headerHost?.headerView {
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

                                                    self.componentView?.cancelListPan()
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

                                if let navigationBarView = self.componentView?.headerHost?.headerView {
                                    if navigationBarView.storiesUnlocked {
                                        self.scrollToStories(peerId: nil)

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

        let storyContent = StoryContentContextImpl(context: self.context, isHidden: self.location == .chatList(groupId: .archive), focusedPeerId: peerId, singlePeer: false, fixedOrder: self.shared.fixedStoryOrder)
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
            if let navigationBarView = self.componentView?.headerHost?.headerView {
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

                    if let navigationBarView = self.componentView?.headerHost?.headerView {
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

    /// The strip opened (CLC: `scrollToStories`, CLCN:1986-2002), its peer brought into view.
    public func scrollToStories(peerId: EnginePeer.Id?) {
        self.componentView?.scrollToStories(animated: false)
        if let peerId, let componentView = self.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView() {
            storyPeerListView.ensureItemVisible(peerId: peerId)
        }
    }
}

/// A story avatar's menu source (CLC: `ChatListHeaderBarContextExtractedContentSource`).
final class ChatListV2HeaderBarContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true

    private let controller: ViewController
    private let sourceNode: ContextExtractedContentContainingNode?
    private let sourceView: ContextExtractedContentContainingView?

    init(controller: ViewController, sourceNode: ContextExtractedContentContainingNode?, sourceView: ContextExtractedContentContainingView?, keepInPlace: Bool) {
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
