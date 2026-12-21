import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramNotices
import AccountContext
import ChatListUI
import UndoUI
import PresentationDataUtils
import AsyncDisplayKit
import ContextUI
import StoryContainerScreen
import ArchiveInfoScreen

// The row actions, copied from `ChatListControllerImpl.loadDisplayNode` (design section 4): opening chats
// (CLC:1502-1664), the archive row, the inline forum and the side list; the action flows are in
// `ChatListV2ScreenActionFlows.swift`.
extension ChatListV2Screen {
    func setupRowActions(_ host: ChatListV2PageInteractionHost) {
        host.push = { [weak self] c in
            self?.push(c)
        }
        host.present = { [weak self] c in
            guard let self else {
                return
            }
            if c is UndoOverlayController {
                self.present(c, in: .current)
            } else {
                self.present(c, in: .window(.root))
            }
        }
        host.openCommunity = { [weak self] communityId in
            guard let self else {
                return
            }
            self.push(self.context.sharedContext.makeCommunityViewScreen(context: self.context, communityId: communityId, mode: .sheet))
        }
        // A bot's OPEN button on its row (CLC:1486-1505).
        host.openWebApp = { [weak self] user in
            guard let self else {
                return
            }
            self.context.sharedContext.openWebApp(
                context: self.context,
                parentController: self,
                updatedPresentationData: nil,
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
        // The header notices' actions (CLC:1472-1484, 1507-1527), shared with the old screen in ChatListUI.
        host.openBirthdaySetup = { [weak self] in
            guard let self else {
                return
            }
            chatListOpenBirthdaySetup(context: self.context, controller: self)
        }
        host.openStarsTopup = { [weak self] amount in
            guard let self else {
                return
            }
            chatListOpenStarsTopup(context: self.context, controller: self, amount: amount)
        }
        host.openAccountFreezeInfo = { [weak self] in
            guard let self else {
                return
            }
            self.push(self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context))
        }
        host.openPhotoSetup = { [weak self] in
            guard let self else {
                return
            }
            chatListOpenPhotoSetup(context: self.context, controller: self)
        }
        host.openPremiumManagement = { [weak self] in
            guard let self else {
                return
            }
            chatListOpenPremiumManagement(context: self.context, controller: self)
        }
        host.peerSelected = { [weak self] peer, threadId, animated, activateInput, promoInfo in
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                if self.interceptsSelection(peer: peer, threadId: threadId, messageId: nil, isListRow: true) {
                    self.clearRowHighlight()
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
                        self.clearRowHighlight()
                        return
                    }
                    
                    var scrollToEndIfExists = false
                    if let layout = self.currentlyAppliedLayout, case .regular = layout.metrics.widthClass {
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
                        self.clearRowHighlight()
                        if self.inlineChatListLocation == .forum(peerId: channel.id) {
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
                        
                        self.clearRowHighlight()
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
                            // The folder the chat was opened from: the chat's "next unread channel" stays in it (CLC:1351).
                            chatListFilter: self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id, completion: { [weak self] controller in
                                guard let self else {
                                    return
                                }
                                self.clearRowHighlight()
                                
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

        host.groupSelected = { [weak self] groupId in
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
                
                self.clearRowHighlight()
                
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
        
        host.deletePeerChat = { [weak self] peerId, joined in
            self?.deletePeerChat(peerId: peerId, joined: joined)
        }
        host.deletePeerThread = { [weak self] peerId, threadId in
            self?.deletePeerThread(peerId: peerId, threadId: threadId)
        }
        host.setPeerThreadStopped = { [weak self] peerId, threadId, isStopped in
            self?.setPeerThreadStopped(peerId: peerId, threadId: threadId, isStopped: isStopped)
        }
        host.setPeerThreadPinned = { [weak self] peerId, threadId, isPinned in
            self?.setPeerThreadPinned(peerId: peerId, threadId: threadId, isPinned: isPinned)
        }
        host.setPeerThreadHidden = { [weak self] peerId, threadId, isHidden in
            self?.setPeerThreadHidden(peerId: peerId, threadId: threadId, isHidden: isHidden)
        }
        host.toggleArchivedFolderHiddenByDefault = { [weak self] in
            self?.toggleArchivedFolderHiddenByDefault()
        }
        host.hidePsa = { [weak self] peerId in
            self?.hidePsa(peerId)
        }
        host.ungroupCommunity = { [weak self] communityId in
            self?.ungroupCommunity(communityId: communityId)
        }
        host.updatePeerGrouping = { [weak self] peerId, group in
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
        host.activateChatPreview = { [weak self] item, threadId, node, gesture, location in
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
                let contextController = makeContextController(presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: archiveContextMenuItems(context: strongSelf.context, group: groupReference.groupId, chatListController: strongSelf) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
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
                            source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                            
                            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: nil, isClosed: nil, chatListController: strongSelf, joined: joined, canSelect: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            strongSelf.presentInGlobalOverlay(contextController)
                        } else {
                            let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .forum(peerId: channel.id), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                            chatListController.navigationPresentation = .master
                            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            strongSelf.presentInGlobalOverlay(contextController)
                        }
                    } else if let peer = peer.peer, peer.id == strongSelf.context.account.peerId, peerData.displayAsTopicList {
                        // The menu, with the gesture that opened it: at the touch, or over the profile as the preview.
                        let isJoined = joined
                        func presentContextMenu(controller: ChatListV2Screen, source: ContextContentSource) {
                            let contextController = makeContextController(context: controller.context, presentationData: controller.presentationData, source: source, items: chatContextMenuItems(context: controller.context, peerId: peer.id, promoInfo: promoInfo, source: .chatList(filter: controller.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: controller, joined: isJoined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                            controller.presentInGlobalOverlay(contextController)
                        }
                        if let location = location {
                            presentContextMenu(controller: strongSelf, source: .location(ChatListV2ContextLocationContentSource(controller: strongSelf, location: location)))
                        } else {
                            // The profile is built only for the preview that shows it; the menu opens once it is built.
                            let context = strongSelf.context
                            Task { @MainActor [weak strongSelf] in
                                let peerInfoController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
                                guard let strongSelf, let peerInfoController else {
                                    return
                                }
                                presentContextMenu(controller: strongSelf, source: .controller(ChatListV2ContextControllerContentSource(controller: peerInfoController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)))
                            }
                        }
                    } else {
                        var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
                        let source: ContextContentSource
                        if case .community = peer.peer {
                            let communityController = strongSelf.makeCommunityViewController(communityId: peer.peerId, mode: .preview)
                            source = .controller(ChatListV2ContextControllerContentSource(controller: communityController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                        } else if let location = location {
                            source = .location(ChatListV2ContextLocationContentSource(controller: strongSelf, location: location))
                        } else {
                            let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peer.peerId), subject: nil, botStart: nil, mode: .standard(.previewing), params: nil)
                            chatController.customNavigationController = strongSelf.navigationController as? NavigationController
                            chatController.canReadHistory.set(false)
                            chatController.dismissPreviewing = { animateIn in
                                return dismissPreviewingImpl?(animateIn) ?? {}
                            }
                            source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                        }
                        
                        let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatContextMenuItems(context: strongSelf.context, peerId: peer.peerId, promoInfo: promoInfo, source: .chatList(filter: strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter), chatListController: strongSelf, joined: joined) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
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
                    source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))
                    
                    let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: source, items: chatForumTopicMenuItems(context: strongSelf.context, peerId: peer.peerId, threadId: threadId, isPinned: isPinned, isClosed: threadInfo?.isClosed, chatListController: strongSelf, joined: joined, canSelect: true) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
                    strongSelf.presentInGlobalOverlay(contextController)
                }
            }
        }
        
        host.openStories = { [weak self] subject, itemNode in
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
        
    }

    func openCommunityView(communityId: EnginePeer.Id) {
        let controller = self.makeCommunityViewController(communityId: communityId)
        self.push(controller)
    }

    func makeCommunityViewController(communityId: EnginePeer.Id, mode: CommunityViewScreenMode = .fullscreen) -> ViewController {
        let controller = self.context.sharedContext.makeCommunityViewScreen(
            context: self.context,
            communityId: communityId,
            mode: mode
        )
        controller.navigationPresentation = .master
        return controller
    }

    /// As `ChatListControllerImpl.dismissAllUndoControllers`: a pending action commits when another starts.
    func dismissAllUndoControllers() {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitAction()
            }
            return true
        })

        // The emoji status picker goes with them (CLC:2722-2725).
        if let emojiStatusSelectionController = self.emojiStatusSelectionController {
            self.emojiStatusSelectionController = nil
            emojiStatusSelectionController.dismiss()
        }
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
}

/// `ChatListControllerImpl`'s private content sources for the previews (copied).
final class ChatListV2ContextControllerContentSource: ContextControllerContentSource {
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

final class ChatListV2ContextLocationContentSource: ContextLocationContentSource {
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
