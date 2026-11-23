import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ContextUI
import GalleryData
import ListMessageItem
import TextFormat
import UndoUI
import ChatInterfaceState
import PeerInfoData
import PeerInfoPaneNode
import ProfileModel

extension ProfileMessageRef {
    init(_ id: EngineMessage.Id) {
        self.init(peerId: id.peerId.toInt64(), namespace: id.namespace, id: id.id)
    }

    var messageId: EngineMessage.Id {
        return EngineMessage.Id(peerId: EnginePeer.Id(self.peerId), namespace: self.namespace, id: self.id)
    }
}

/// The tabs' message menus and what their items do (report K §1.2–§1.4): a list row's menu and a grid tile's preview,
/// View in Chat, Copy Link, Forward (§5.3, both paths) and Delete. Today's `PeerInfoScreenNode` members, ported over the
/// environment; the menus themselves are `profileMessageMenu`.
final class ProfileMessageActions: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let messageHandler: ProfileMessageHandler
    /// Both weak: the router holds this handler, and the presenter holds the router; the screen owns all three.
    private weak var menuPresenter: ProfileMenuPresenter?
    private weak var router: ProfileActionRouter?
    /// Today's `shareStatusDisposable`: a multi-chat forward's sending.
    private let shareStatusDisposable = MetaDisposable()
    private var hapticFeedback: HapticFeedback?

    init(environment: ProfileActionEnvironment, messageHandler: ProfileMessageHandler, menuPresenter: ProfileMenuPresenter, router: ProfileActionRouter) {
        self.environment = environment
        self.messageHandler = messageHandler
        self.menuPresenter = menuPresenter
        self.router = router
    }

    deinit {
        self.shareStatusDisposable.dispose()
    }

    private var context: AccountContext {
        return self.environment.context
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case let .viewMessageInChat(message):
            self.openSharedMediaMessageInChat(id: message.messageId)
        case let .copyLink(link):
            UIPasteboard.general.string = link
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            self.environment.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        case let .forwardMessages(messages):
            self.forwardMessages(Set(messages.map(\.messageId)))
        case let .deleteMessages(messages, forEveryone):
            self.router?.perform(.selectionDone)
            let _ = self.context.engine.messages.deleteMessagesInteractively(messageIds: messages.map(\.messageId), type: forEveryone ? .forEveryone : .forLocalPeer).startStandalone()
        default:
            return false
        }
        return true
    }

    // MARK: - The menus (K §1.3, §1.4)

    /// What the menu reads about a message: today's copy-protection, secret-chat, autoremove and delete conditions.
    private func menuInput(message: EngineMessage, style: ProfileMessageMenuStyle, linkForCopying: String?, actions: ChatAvailableMessageActions, messagePeer: EnginePeer?) -> ProfileMessageMenuInput {
        var isScreenCopyProtected = false
        if let data = self.environment.data {
            isScreenCopyProtected = peerInfoIsCopyProtected(data: data, sharedMediaFromForumTopic: self.environment.controller?.sharedMediaFromForumTopic)
        }
        let rawMessage = message._asMessage()
        let deleteNaming: ProfileDeleteNaming?
        switch messagePeer {
        case let .user(user):
            deleteNaming = .user(name: EnginePeer(user).compactDisplayTitle)
        case let .channel(channel):
            if case .broadcast = channel.info {
                deleteNaming = .broadcastChannel
            } else {
                deleteNaming = .other
            }
        case .none:
            deleteNaming = nil
        default:
            deleteNaming = .other
        }
        return ProfileMessageMenuInput(
            message: ProfileMessageRef(message.id),
            style: style,
            linkForCopying: linkForCopying,
            isCopyProtected: rawMessage.isCopyProtected() || isScreenCopyProtected,
            isSecretChat: message.id.peerId.namespace == Namespaces.Peer.SecretChat,
            hasAutoremoveTimeout: rawMessage.minAutoremoveOrClearTimeout != nil,
            containsSecretMedia: message.containsSecretMedia,
            canDeleteGlobally: actions.options.contains(.deleteGlobally),
            canDeleteLocally: actions.options.contains(.deleteLocally),
            deleteNaming: deleteNaming,
            isSearching: self.environment.isSearching
        )
    }

    /// The available actions and the message's own peer, which names Delete's global option. Delivered on the main
    /// queue: the menu is built from them with the screen's state (its data, the search, the presentation data), which
    /// only the main queue writes.
    private func menuData(message: EngineMessage) -> Signal<(ChatAvailableMessageActions, EnginePeer?), NoError> {
        let context = self.context
        return combineLatest(
            context.sharedContext.chatAvailableMessageActions(engine: context.engine, accountPeerId: context.account.peerId, messageIds: [message.id], keepUpdated: false),
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: message.id.peerId))
        )
        |> map { actions, peer in
            return (actions, peer)
        }
        |> deliverOnMainQueue
    }

    /// A list row's long press (K §1.3): the row is taken into the menu, which goes into the window's overlay.
    func openMessageContextMenu(message: EngineMessage, node: ASDisplayNode, gesture: ContextGesture?) {
        guard let node = node as? ContextExtractedContentContainingNode else {
            return
        }
        self.context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [message])

        // The link a link row shows: Copy Link copies it.
        var linkForCopying: String?
        var currentSupernode: ASDisplayNode? = node
        while let supernode = currentSupernode {
            if let snippetNode = supernode as? ListMessageSnippetItemNode {
                linkForCopying = snippetNode.currentPrimaryUrl
                break
            }
            currentSupernode = supernode.supernode
        }

        let _ = (self.menuData(message: message)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] actions, messagePeer in
            guard let self else {
                return
            }
            let entries = profileMessageMenu(self.menuInput(message: message, style: .listRow, linkForCopying: linkForCopying, actions: actions, messagePeer: messagePeer))
            self.menuPresenter?.present(.single(entries), tip: nil, anchor: .extractedNode(node), gesture: gesture, overlay: .window, passthroughTouchEvent: nil, dismissed: {})
        })
    }

    /// A grid tile's long press (K §1.4): the gallery as the preview, in the controller's overlay. A tile with no gallery
    /// preview (none, or an instant page) cancels its gesture, so no highlight stays on the grid (K §10.3).
    func openMessageContextActions(message: EngineMessage, node: ASDisplayNode, rect: CGRect, gesture: ContextGesture?) {
        guard let controller = self.environment.controller else {
            gesture?.cancel()
            return
        }
        // The preview browses the chat the tabs list: for a supergroup's pre-migration history the message's own peer is
        // a deactivated basic group, and for a direct-messages thread the whole channel.
        let sharedMediaChatLocation = controller.sharedMediaChatLocation
        let _ = (chatMediaListPreviewControllerData(context: self.context, chatLocation: sharedMediaChatLocation.chatLocation, chatFilterTag: nil, chatLocationContextHolder: sharedMediaChatLocation.chatLocationContextHolder, message: message._asMessage(), standalone: false, reverseMessageGalleryOrder: false, navigationController: self.environment.navigationController)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] previewData in
            guard let self, let previewData, case let .gallery(gallery) = previewData else {
                gesture?.cancel()
                return
            }
            gallery.setHintWillBePresentedInPreviewingContext(true)
            let entries = self.menuData(message: message)
            |> map { [weak self] actions, messagePeer -> [ProfileMenuEntry] in
                guard let self else {
                    return []
                }
                return profileMessageMenu(self.menuInput(message: message, style: .gridPreview, linkForCopying: nil, actions: actions, messagePeer: messagePeer))
            }
            guard let menuPresenter = self.menuPresenter else {
                gesture?.cancel()
                return
            }
            menuPresenter.present(entries, tip: nil, anchor: .preview(controller: gallery, sourceView: node.view, sourceRect: rect, passthroughTouches: false), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {})
        })
    }

    // MARK: - View in Chat (K §1.3)

    private func openSharedMediaMessageInChat(id: EngineMessage.Id) {
        let open: (EngineMessage) -> Void = { [weak self] message in
            guard let self, let destination = self.sharedMediaMessageChatDestination(message: message) else {
                return
            }
            self.openSharedMediaChat(destination: destination, messageId: message.id, navigation: .push)
        }
        if let message = self.messageHandler.findMessage(id: id) {
            open(message)
        } else {
            let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))
            |> deliverOnMainQueue).startStandalone(next: { message in
                if let message {
                    open(message)
                }
            })
        }
    }

    /// Where "View in Chat" opens a message the tabs list.
    func sharedMediaMessageChatDestination(message: EngineMessage) -> PeerInfoMessageChatDestination? {
        var listedThread: ChatReplyThreadMessage?
        if case let .replyThread(thread) = self.environment.controller?.sharedMediaChatLocation.chatLocation {
            listedThread = thread
        }
        return peerInfoMessageChatDestination(message: message, listedPeer: self.environment.data?.chatPeer, listedThread: listedThread)
    }

    /// How "View in Chat" leaves the profile (today's `SharedMediaChatNavigation`).
    enum SharedMediaChatNavigation {
        /// Push the chat on top of the profile; the chat's first purposeful action then removes the profile (and, for a
        /// plain chat, other chats' copies). The tabs' menus.
        case push
        /// Go back to an open copy of the chat, or replace the stack. The media calendar.
        case returnToExisting
    }

    /// Today's `openSharedMediaChat`: a forum topic resolves through `navigateToForumThread`; a thread returns to an open
    /// copy of it when there is one; a plain chat is pushed and its purposeful action removes every profile
    /// (`PeerInfoScreen`, this one included) and every other `.peer` chat but the topmost on this profile's peer.
    func openSharedMediaChat(destination: PeerInfoMessageChatDestination, messageId: EngineMessage.Id, navigation: SharedMediaChatNavigation) {
        guard let navigationController = self.environment.navigationController else {
            return
        }
        let context = self.context
        // navigateToForumThread always highlights the message, so every destination does.
        let subject: ChatControllerSubject = .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false)

        switch destination {
        case let .forumTopic(peerId, threadId):
            let keepStack: NavigateToChatKeepStack
            switch navigation {
            case .push:
                keepStack = .default
            case .returnToExisting:
                keepStack = .never
            }
            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peerId, threadId: threadId, messageId: messageId, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: keepStack, animated: true).startStandalone()
        case let .replyThread(thread):
            // The navigator goes back to an open copy of a forum or direct-messages thread, which pops the profile as
            // well. It never matches any other thread, so there a second copy is pushed, and its first purposeful action
            // removes this profile and the copy the profile was opened from.
            let openCopies = navigationController.viewControllers.filter { controller in
                guard let controller = controller as? ChatController else {
                    return false
                }
                return controller.chatLocation.peerId == thread.peerId && controller.chatLocation.threadId == thread.threadId
            }
            var purposefulAction: (() -> Void)?
            if let openCopy = openCopies.last as? ChatController, thread.isForumPost || thread.isMonoforumPost {
                // The navigator installs the action on the copy it returns to (the topmost one); keep that copy's own.
                purposefulAction = openCopy.purposefulAction
            } else if case .push = navigation {
                var removedControllers: [Weak<UIViewController>] = openCopies.map { Weak($0) }
                if let controller = self.environment.controller {
                    removedControllers.append(Weak(controller))
                }
                purposefulAction = {
                    navigationController.setViewControllers(navigationController.viewControllers.filter { controller in
                        return !removedControllers.contains(where: { $0.value === controller })
                    }, animated: false)
                }
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .replyThread(thread), subject: subject, keepStack: navigation == .push ? .always : .never, useExisting: true, purposefulAction: purposefulAction))
        case let .peer(peer):
            switch navigation {
            case .push:
                let currentPeerId = self.environment.chatPeerId
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .always, useExisting: false, purposefulAction: {
                    var viewControllers = navigationController.viewControllers
                    var indexesToRemove = Set<Int>()
                    var keptCurrentChatController = false
                    var index: Int = viewControllers.count - 1
                    for controller in viewControllers.reversed() {
                        if let controller = controller as? ChatController, case let .peer(peerId) = controller.chatLocation {
                            if peerId == currentPeerId && !keptCurrentChatController {
                                keptCurrentChatController = true
                            } else {
                                indexesToRemove.insert(index)
                            }
                        } else if controller is PeerInfoScreen {
                            indexesToRemove.insert(index)
                        }
                        index -= 1
                    }
                    for i in indexesToRemove.sorted().reversed() {
                        viewControllers.remove(at: i)
                    }
                    navigationController.setViewControllers(viewControllers, animated: false)
                }))
            case .returnToExisting:
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .never, useExisting: true))
            }
        }
    }

    // MARK: - Forward (K §5.3)

    /// Today's `forwardMessages`: the chat picker; several chats get the messages with the comment and a toast (the
    /// selection stays), Saved Messages gets them with a toast, and another chat opens with them attached.
    func forwardMessages(_ messageIds: Set<EngineMessage.Id>) {
        guard !messageIds.isEmpty else {
            return
        }
        let context = self.context
        let peerSelectionController = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, updatedPresentationData: self.environment.updatedPresentationData, filter: [.onlyWriteable, .excludeDisabled, .displaySearchPeerDetails, .displayChatListRows], hasFilters: true, multipleSelection: true, selectForumThreads: true))
        peerSelectionController.multiplePeersSelected = { [weak self, weak peerSelectionController] peers, peerMap, messageText, _, forwardOptions, _ in
            guard let self, let peerSelectionController else {
                return
            }
            peerSelectionController.dismiss()

            var result: [EnqueueMessage] = []
            if messageText.string.count > 0 {
                let inputText = convertMarkdownToAttributes(messageText)
                for text in breakChatInputText(trimChatInputText(inputText)) {
                    if text.length != 0 {
                        var attributes: [EngineMessage.Attribute] = []
                        let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
                        if !entities.isEmpty {
                            attributes.append(TextEntitiesMessageAttribute(entities: entities))
                        }
                        result.append(.message(text: text.string, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))
                    }
                }
            }

            var attributes: [EngineMessage.Attribute] = []
            attributes.append(ForwardOptionsMessageAttribute(hideNames: forwardOptions?.hideNames == true, hideCaptions: forwardOptions?.hideCaptions == true))
            result.append(contentsOf: messageIds.map { messageId -> EnqueueMessage in
                return .forward(source: messageId, threadId: nil, grouping: .auto, attributes: attributes, correlationId: nil)
            })

            var displayPeers: [EnginePeer] = []
            for peer in peers {
                let _ = (enqueueMessages(account: context.account, peerId: peer.id, messages: result)
                |> deliverOnMainQueue).startStandalone(next: { [weak self] messageIds in
                    guard let self else {
                        return
                    }
                    self.shareStatusDisposable.set((combineLatest(self.pendingSent(messageIds))
                    |> deliverOnMainQueue).startStrict())
                })
                if case let .secretChat(secretPeer) = peer {
                    if let peer = peerMap[secretPeer.regularPeerId] {
                        displayPeers.append(peer)
                    }
                } else {
                    displayPeers.append(peer)
                }
            }

            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let strings = presentationData.strings
            let accountPeerId = context.account.peerId
            let name: (EnginePeer) -> String = { peer in
                let name = peer.id == accountPeerId ? strings.DialogList_SavedMessages : peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
                return name.replacingOccurrences(of: "**", with: "")
            }
            let one = messageIds.count == 1
            let text: String
            var savedMessages = false
            if displayPeers.count == 1, let peerId = displayPeers.first?.id, peerId == accountPeerId {
                text = one ? strings.Conversation_ForwardTooltip_SavedMessages_One : strings.Conversation_ForwardTooltip_SavedMessages_Many
                savedMessages = true
            } else if displayPeers.count == 1, let peer = displayPeers.first {
                text = one ? strings.Conversation_ForwardTooltip_Chat_One(name(peer)).string : strings.Conversation_ForwardTooltip_Chat_Many(name(peer)).string
            } else if displayPeers.count == 2, let firstPeer = displayPeers.first, let secondPeer = displayPeers.last {
                text = one ? strings.Conversation_ForwardTooltip_TwoChats_One(name(firstPeer), name(secondPeer)).string : strings.Conversation_ForwardTooltip_TwoChats_Many(name(firstPeer), name(secondPeer)).string
            } else if let peer = displayPeers.first {
                // Today's many-chats line names the first chat without the Saved Messages substitution.
                let peerName = peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder).replacingOccurrences(of: "**", with: "")
                text = one ? strings.Conversation_ForwardTooltip_ManyChats_One(peerName, "\(displayPeers.count - 1)").string : strings.Conversation_ForwardTooltip_ManyChats_Many(peerName, "\(displayPeers.count - 1)").string
            } else {
                text = ""
            }
            self.presentForwardToast(text: text, savedMessages: savedMessages, forceOpenChat: true)
        }
        peerSelectionController.peerSelected = { [weak self, weak peerSelectionController] peer, threadId in
            guard let self, peerSelectionController != nil else {
                return
            }
            let peerId = peer.id
            if peerId == context.account.peerId {
                Queue.mainQueue().after(0.88) { [weak self] in
                    guard let self else {
                        return
                    }
                    if self.hapticFeedback == nil {
                        self.hapticFeedback = HapticFeedback()
                    }
                    self.hapticFeedback?.success()
                }
                let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
                self.presentForwardToast(text: messageIds.count == 1 ? strings.Conversation_ForwardTooltip_SavedMessages_One : strings.Conversation_ForwardTooltip_SavedMessages_Many, savedMessages: true, forceOpenChat: false)

                self.router?.perform(.selectionDone)

                let _ = (enqueueMessages(account: context.account, peerId: peerId, messages: messageIds.map { id -> EnqueueMessage in
                    return .forward(source: id, threadId: nil, grouping: .auto, attributes: [], correlationId: nil)
                })
                |> deliverOnMainQueue).startStandalone(next: { [weak self] messageIds in
                    guard let self else {
                        return
                    }
                    self.environment.activeActionDisposable.set((combineLatest(self.pendingSent(messageIds))
                    |> deliverOnMainQueue).startStrict())
                })
                peerSelectionController?.dismiss()
            } else {
                let _ = (ChatInterfaceState.update(engine: context.engine, peerId: peerId, threadId: threadId, { currentState in
                    return currentState.withUpdatedForwardMessageIds(Array(messageIds))
                })
                |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    let proceed: (ChatController) -> Void = { [weak self] chatController in
                        guard let self else {
                            return
                        }
                        self.router?.perform(.selectionDone)
                        guard let navigationController = self.environment.navigationController else {
                            return
                        }
                        // The chat goes below the picker (and below the topic list for a thread), and the pickers leave
                        // once it is ready.
                        var viewControllers = navigationController.viewControllers
                        if threadId != nil {
                            viewControllers.insert(chatController, at: viewControllers.count - 2)
                        } else {
                            viewControllers.insert(chatController, at: viewControllers.count - 1)
                        }
                        navigationController.setViewControllers(viewControllers, animated: false)

                        self.environment.activeActionDisposable.set((chatController.ready.get()
                        |> filter { $0 }
                        |> take(1)
                        |> deliverOnMainQueue).startStrict(next: { [weak navigationController] _ in
                            viewControllers.removeAll(where: { $0 is PeerSelectionController })
                            navigationController?.setViewControllers(viewControllers, animated: true)
                        }))
                    }
                    if let threadId {
                        let _ = (context.sharedContext.chatControllerForForumThread(context: context, peerId: peerId, threadId: threadId)
                        |> deliverOnMainQueue).startStandalone(next: { chatController in
                            proceed(chatController)
                        })
                    } else {
                        proceed(context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peerId), subject: .none, botStart: nil, mode: .standard(.default), params: nil))
                    }
                })
            }
        }
        self.environment.push(peerSelectionController)
    }

    /// Completes once every enqueued message has left the pending queue.
    private func pendingSent(_ messageIds: [EngineMessage.Id?]) -> [Signal<Bool, NoError>] {
        guard let pendingMessageManager = self.context.account.pendingMessageManager else {
            return []
        }
        return messageIds.compactMap { id -> Signal<Bool, NoError>? in
            guard let id else {
                return nil
            }
            return pendingMessageManager.pendingMessageStatus(id)
            |> mapToSignal { status, _ -> Signal<Bool, NoError> in
                if status != nil {
                    return .never()
                } else {
                    return .single(true)
                }
            }
            |> take(1)
        }
    }

    /// Today's forward toast; a Saved Messages one opens Saved Messages from its button (the multi-chat path forcing the
    /// chat open, as today).
    private func presentForwardToast(text: String, savedMessages: Bool, forceOpenChat: Bool) {
        let context = self.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.environment.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] action in
            if savedMessages, action == .info, self != nil {
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                    guard let self, let peer, let navigationController = self.environment.navigationController else {
                        return
                    }
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), forceOpenChat: forceOpenChat))
                })
            }
            return false
        }), in: .current)
    }
}
