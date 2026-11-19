import Foundation
import UIKit
import SafariServices
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatControllerInteraction
import ChatHistorySearchContainerNode
import MediaResources
import TelegramUIPreferences
import OpenInExternalAppUI
import PresentationDataUtils
import ContextUI
import ListMessageItem
import AppBundle
import TextFormat
import OverlayStatusController
import HashtagSearchUI
import UrlWhitelist

/// What the tabs open (report K §1.1, §1.5–§1.8): a message in the gallery, an instant page, a link, a peer, a link's
/// long-press sheet. Today's `PeerInfoScreenNode` members (`PeerInfoScreenOpenMessage`, `PeerInfoScreenOpenURL`, the
/// interaction's `openInstantPage` and `longTap`), ported over the environment.
final class ProfileMessageHandler {
    private let environment: ProfileActionEnvironment
    /// The gallery's edit (draw over a photo, sent as a reply).
    private let mediaEditing: ProfileMediaEditing

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
        self.mediaEditing = ProfileMediaEditing(environment: environment)
    }

    private var context: AccountContext {
        return self.environment.context
    }

    private func endEditing() {
        self.environment.controller?.view.endEditing(true)
    }

    /// The message a tab (or the in-profile search) shows: the search's first, as today.
    func findMessage(id: EngineMessage.Id) -> EngineMessage? {
        if let searchContentNode = self.environment.searchContentNode, let message = searchContentNode.messageForGallery(id) {
            self.context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [message])
            return message
        }
        return self.environment.paneContainer?.findLoadedMessage(id: id)
    }

    // MARK: - A message (K §1.1)

    func openMessage(id: EngineMessage.Id) -> Bool {
        guard let controller = self.environment.controller, let navigationController = controller.navigationController as? NavigationController else {
            return false
        }
        guard let galleryMessage = self.findMessage(id: id) else {
            return false
        }
        self.endEditing()

        let context = self.context
        // The gallery browses the chat the tabs (and the in-profile search) list.
        let sharedMediaChatLocation = controller.sharedMediaChatLocation
        return context.sharedContext.openChatMessage(OpenChatMessageParams(context: context, chatLocation: sharedMediaChatLocation.chatLocation, chatFilterTag: nil, chatLocationContextHolder: sharedMediaChatLocation.chatLocationContextHolder, message: galleryMessage._asMessage(), standalone: false, reverseMessageGalleryOrder: true, navigationController: navigationController, dismissInput: { [weak self] in
            self?.endEditing()
        }, present: { [weak self] c, a, _ in
            self?.environment.controller?.present(c, in: .window(.root), with: a, blockInteraction: true)
        }, transitionNode: { [weak self] messageId, media, _ in
            return self?.environment.paneContainer?.transitionNodeForGallery(messageId: messageId, media: EngineMedia(media))
        }, addToTransitionSurface: { [weak self] view in
            self?.environment.paneContainer?.currentPane?.node.addToTransitionSurface(view: view)
        }, openUrl: { [weak self] url in
            self?.openUrl(url: url, concealed: false, external: false)
        }, openPeer: { [weak self] peer, navigation in
            self?.openPeer(peerId: peer.id, navigation: navigation)
        }, callPeer: { _, _ in
        }, openConferenceCall: { _ in
        }, enqueueMessage: { _ in
        }, sendSticker: nil, sendEmoji: nil, setupTemporaryHiddenMedia: { _, _, _ in }, chatAvatarHiddenMedia: { _, _ in }, actionInteraction: GalleryControllerActionInteraction(openUrl: { [weak self] url, _, forceExternal in
            self?.openUrl(url: url, concealed: false, external: forceExternal)
        }, openUrlIn: { [weak self] url in
            self?.openUrlIn(url)
        }, openPeerMention: { [weak self] mention in
            self?.openPeerMention(mention)
        }, openPeer: { [weak self] peer in
            self?.openPeer(peerId: peer.id, navigation: .default)
        }, openHashtag: { [weak self] peerName, hashtag in
            self?.openHashtag(hashtag, peerName: peerName)
        }, openBotCommand: { _ in
        }, openAd: { _ in
        }, addContact: { [weak self] phoneNumber in
            context.sharedContext.openAddContact(context: context, peer: nil, firstName: "", lastName: "", phoneNumber: phoneNumber, label: defaultContactLabel, present: { [weak self] controller, arguments in
                self?.environment.controller?.present(controller, in: .window(.root), with: arguments)
            }, pushController: { [weak self] controller in
                self?.environment.push(controller)
            }, completed: {})
        }, storeMediaPlaybackState: { messageId, timestamp, playbackRate in
            var storedState: MediaPlaybackStoredState?
            if let timestamp {
                storedState = MediaPlaybackStoredState(timestamp: timestamp, playbackRate: AudioPlaybackRate(playbackRate))
            }
            let _ = updateMediaPlaybackStoredStateInteractively(engine: context.engine, messageId: messageId, state: storedState).startStandalone()
        }, editMedia: { [weak self] messageId, snapshots, transitionCompletion in
            self?.mediaEditing.editMedia(messageId: messageId, snapshots: snapshots, transitionCompletion: transitionCompletion)
        }, updateCanReadHistory: { _ in
        }, sendSticker: nil), centralItemUpdated: { [weak self] messageId in
            guard let paneContainer = self?.environment.paneContainer else {
                return
            }
            let _ = paneContainer.requestExpandTabs?()
            paneContainer.currentPane?.node.ensureMessageIsVisible(id: messageId)
        }))
    }

    /// K §1.7: a link preview's instant page, for a message the tabs (or the search) show.
    func openInstantPage(message: EngineMessage, associatedData: ChatMessageItemAssociatedData?) {
        guard let navigationController = self.environment.navigationController, let foundMessage = self.findMessage(id: message.id) else {
            return
        }
        if let controller = self.context.sharedContext.makeInstantPageController(context: self.context, message: foundMessage, sourcePeerType: associatedData?.automaticDownloadPeerType) {
            navigationController.pushViewController(controller)
        }
    }

    // MARK: - Links and peers (K §1.6)

    func openUrl(_ url: ChatControllerInteraction.OpenUrl) {
        self.openUrl(url: url.url, concealed: url.concealed, forceConcealed: url.forceConcealed, external: url.external ?? false)
    }

    /// Today's `openUrl`: a user-generated link, with the concealed-link alert, resolved and opened in the generic
    /// context; a peer it names opens as `openPeer` does.
    func openUrl(url: String, concealed: Bool, forceConcealed: Bool = false, external: Bool, forceExternal: Bool = false) {
        let context = self.context
        let _ = context.sharedContext.openUserGeneratedUrl(context: context, peerId: self.environment.chatPeerId, url: url, webpage: nil, concealed: concealed, forceConcealed: forceConcealed, skipUrlAuth: false, skipConcealedAlert: false, forceDark: false, present: { [weak self] c in
            self?.environment.present(c)
        }, openResolved: { [weak self] tempResolved in
            guard let self else {
                return
            }
            let result: ResolvedUrl = external ? .externalUrl(url) : tempResolved
            context.sharedContext.openResolvedUrl(result, context: context, urlContext: .generic, navigationController: self.environment.navigationController, forceExternal: forceExternal, forceUpdate: false, openPeer: { [weak self] peer, navigation in
                self?.openPeer(peerId: peer.id, navigation: navigation)
            }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: { _, _, _ in
            }, present: { [weak self] c, a in
                self?.environment.controller?.present(c, in: .window(.root), with: a)
            }, dismissInput: { [weak self] in
                self?.endEditing()
            }, contentContext: nil, progress: nil, completion: nil)
        }, progress: nil, alertDisplayUpdated: nil, concealedAlertOption: nil)
    }

    /// Today's static `PeerInfoScreenImpl.openPeer`: the chat keeps the stack (`keepStack: .always`); the navigation the
    /// tab asked for is honoured.
    func openPeer(peerId: EnginePeer.Id, navigation: ChatControllerInteractionNavigateToPeer) {
        guard let navigationController = self.environment.navigationController else {
            return
        }
        let context = self.context
        let environment = self.environment
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] peer in
            guard let peer else {
                return
            }
            switch navigation {
            case .default:
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
            case let .chat(_, subject, peekData):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .always, peekData: peekData))
            case .info:
                if peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil {
                    // `navigationController` is captured strongly, as the enclosing closure's: the task lives only until
                    // the local read finishes.
                    Task { @MainActor in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: environment?.controller, push: { infoController in
                            navigationController.pushViewController(infoController)
                        })
                    }
                }
            case let .withBotStartPayload(startPayload):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botStart: startPayload))
            case let .withAttachBot(attachBotStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
            case let .withBotApp(botAppStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botAppStart: botAppStart))
            }
        })
    }

    /// Today's `openResolved`, for a mention: the chat's context, the chat keeping the stack.
    private func openResolved(_ result: ResolvedUrl) {
        guard let navigationController = self.environment.navigationController else {
            return
        }
        let context = self.context
        context.sharedContext.openResolvedUrl(result, context: context, urlContext: .chat(peerId: self.environment.chatPeerId, message: nil, updatedPresentationData: self.environment.updatedPresentationData), navigationController: navigationController, forceExternal: false, forceUpdate: false, openPeer: { [weak self] peer, navigation in
            guard let self else {
                return
            }
            switch navigation {
            case let .chat(inputState, subject, peekData):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, updateTextInputState: inputState, activateInput: inputState != nil ? .text : nil, keepStack: .always, peekData: peekData))
            case .info:
                if peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil {
                    Task { @MainActor [weak self] in
                        context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: self?.environment.controller, push: { infoController in
                            self?.environment.push(infoController)
                        })
                    }
                }
            case let .withBotStartPayload(startPayload):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botStart: startPayload, keepStack: .always))
            case let .withAttachBot(attachBotStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
            case let .withBotApp(botAppStart):
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botAppStart: botAppStart))
            default:
                break
            }
        }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: { _, _, _ in
        }, present: { [weak self] c, a in
            self?.environment.controller?.present(c, in: .window(.root), with: a)
        }, dismissInput: { [weak self] in
            self?.endEditing()
        }, contentContext: nil, progress: nil, completion: nil)
    }

    /// The gallery's "Open in…".
    func openUrlIn(_ url: String) {
        let context = self.context
        let actionSheet = OpenInOptionsScreen(context: context, updatedPresentationData: self.environment.updatedPresentationData, item: .url(url: url), openUrl: { [weak self] url in
            guard let self, let navigationController = self.environment.navigationController else {
                return
            }
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: true, presentationData: self.environment.presentationData, navigationController: navigationController, dismissInput: {})
        })
        self.environment.push(actionSheet)
    }

    /// Today's loading indicator for a resolution: shown after 0.15 s, its cancel cancelling the resolution.
    private func progressSignal(cancel: @escaping () -> Void) -> Signal<Never, NoError> {
        let presentationData = self.environment.presentationData
        return Signal<Never, NoError> { [weak self] _ in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                cancel()
            }))
            self?.environment.present(controller)
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
    }

    /// The gallery's @mention: resolved, a bot opening its chat; a name that resolves to nothing says so.
    func openPeerMention(_ name: String, navigation: ChatControllerInteractionNavigateToPeer = .default) {
        let disposable = self.environment.resolvePeerByNameDisposable
        let progressDisposable = self.progressSignal(cancel: {
            disposable.set(nil)
        }).start()
        let resolveSignal = self.context.engine.peers.resolvePeerByName(name: name, referrer: nil, ageLimit: 10)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(result) = result else {
                return .complete()
            }
            return .single(result)
        }
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        disposable.set((resolveSignal
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
            guard let self else {
                return
            }
            if let peer {
                var navigation = navigation
                if case .default = navigation, case let .user(user) = peer, user.botInfo != nil {
                    navigation = .chat(textInputState: nil, subject: nil, peekData: nil)
                }
                self.openResolved(.peer(peer._asPeer(), navigation))
            } else {
                let strings = self.environment.presentationData.strings
                self.environment.present(textAlertController(context: self.context, updatedPresentationData: self.environment.updatedPresentationData, title: nil, text: strings.Resolve_ErrorNotFound, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]))
            }
        }))
    }

    /// The gallery's #hashtag: searched in the named chat, or in this one.
    func openHashtag(_ hashtag: String, peerName: String?) {
        let context = self.context
        let disposable = self.environment.resolvePeerByNameDisposable
        var resolveSignal: Signal<EnginePeer?, NoError>
        if let peerName {
            resolveSignal = context.engine.peers.resolvePeerByName(name: peerName, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                guard case let .result(result) = result else {
                    return .complete()
                }
                return .single(result)
            }
        } else {
            resolveSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.environment.chatPeerId))
            |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                if let peer {
                    return .single(peer)
                } else {
                    return .never()
                }
            }
            |> map { Optional($0) }
        }
        let progressDisposable = self.progressSignal(cancel: {
            disposable.set(nil)
        }).start()
        resolveSignal = resolveSignal
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        disposable.set((resolveSignal
        |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
            guard let self, !hashtag.isEmpty else {
                return
            }
            self.environment.push(HashtagSearchController(context: context, peer: peer, query: hashtag))
        }))
    }

    // MARK: - A link's long press (K §1.5)

    /// Today's (master's ad784c6ff0): a menu at the link with Open (or Open In), Copy Link and Add to Reading List, from
    /// the row's content or message node, else the link found among the tab's link rows, else the screen's centre.
    func longTap(_ action: ChatControllerInteractionLongTapAction, params: ChatControllerInteraction.LongTapParams?) {
        self.endEditing()
        guard case let .url(url) = action else {
            return
        }
        let context = self.context
        let presentationData = self.environment.presentationData
        let strings = presentationData.strings
        let canOpenIn = availableOpenInOptions(context: context, item: .url(url: url)).count > 1
        let openText = canOpenIn ? strings.Conversation_FileOpenIn : strings.Conversation_LinkDialogOpen
        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: openText, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, f in
            f(.default)
            guard let self else {
                return
            }
            if canOpenIn {
                self.endEditing()
                self.openUrlIn(url)
            } else {
                context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: true, presentationData: self.environment.presentationData, navigationController: self.environment.navigationController, dismissInput: {})
            }
        })))
        items.append(.action(ContextMenuActionItem(text: strings.ShareMenu_CopyShareLink, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            // As today: no toast.
            UIPasteboard.general.string = url
        })))
        items.append(.action(ContextMenuActionItem(text: strings.Conversation_AddToReadingList, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            if let link = URL(string: url) {
                let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
            }
        })))
        let source: ContextContentSource
        if let contentNode = params?.contentNode {
            source = .reference(ProfileLinkContextReferenceContentSource(sourceView: contentNode.view))
        } else if let messageNode = params?.messageNode {
            source = .reference(ProfileLinkContextReferenceContentSource(sourceView: messageNode.view))
        } else if let location = self.linkContextMenuLocation(url: url) {
            source = .location(ProfileLinkContextLocationContentSource(location: location))
        } else if let view = self.environment.controller?.view {
            source = .location(ProfileLinkContextLocationContentSource(location: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)))
        } else {
            return
        }
        let contextController = makeContextController(presentationData: presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: params?.gesture, gesture: nil)
        self.endEditing()
        self.environment.controller?.presentInGlobalOverlay(contextController)
    }

    /// Today's `linkContextMenuLocation`: the long-pressed link's centre on screen, found among the open tab's visible
    /// link rows (they report a long tap with the message only).
    private func linkContextMenuLocation(url: String) -> CGPoint? {
        guard let paneNode = self.environment.paneContainer?.currentPane?.node else {
            return nil
        }
        var result: CGPoint?
        func search(_ node: ASDisplayNode) {
            if result != nil {
                return
            }
            if let itemNode = node as? ListMessageSnippetItemNode {
                let linkNode = itemNode.linkNode
                if let attributedString = linkNode.cachedLayout?.attributedString {
                    attributedString.enumerateAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), in: NSRange(location: 0, length: attributedString.length), options: []) { value, range, stop in
                        guard let value = value as? String, value == url else {
                            return
                        }
                        if let rects = linkNode.attributeRects(name: TelegramTextAttributes.URL, at: range.location), let firstRect = rects.first {
                            let rect = rects.dropFirst().reduce(firstRect, { $0.union($1) })
                            result = linkNode.view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                        } else {
                            result = linkNode.view.convert(CGPoint(x: linkNode.bounds.midX, y: linkNode.bounds.midY), to: nil)
                        }
                        stop.pointee = true
                    }
                }
                return
            }
            for subnode in node.subnodes ?? [] {
                search(subnode)
            }
        }
        search(paneNode)
        return result
    }
}

private final class ProfileLinkContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

private final class ProfileLinkContextLocationContentSource: ContextLocationContentSource {
    private let location: CGPoint

    init(location: CGPoint) {
        self.location = location
    }

    func transitionInfo() -> ContextControllerLocationViewInfo? {
        return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
