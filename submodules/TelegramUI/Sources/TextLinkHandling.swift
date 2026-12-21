import Foundation
import UIKit
import TelegramCore
import Display
import SwiftSignalKit
import TelegramUIPreferences
import AccountContext
import AccountContext
import SafariServices
import OpenInExternalAppUI
import InstantPageUI
import HashtagSearchUI
import StickerPackPreviewUI
import JoinLinkPreviewUI
import PresentationDataUtils
import UrlWhitelist
import UndoUI
import ContextUI
import BrowserUI

func handleTextLinkActionImpl(context: AccountContext, peerId: EnginePeer.Id?, navigateDisposable: MetaDisposable, controller: ViewController, action: TextLinkItemActionType, itemLink: TextLinkItem, sourceView: UIView?, sourceRect: CGRect?) {
    let presentationData = context.sharedContext.currentPresentationData.with({ $0 })
    
    let presentImpl: (ViewController, Any?) -> Void = { controllerToPresent, _ in
        controller.present(controllerToPresent, in: .window(.root))
    }
    
    let openResolvedPeerImpl: (EnginePeer?, ChatControllerInteractionNavigateToPeer) -> Void = { [weak controller] peer, navigation in
        guard let peer else {
            controller?.present(textAlertController(context: context, updatedPresentationData: nil, title: nil, text: presentationData.strings.Resolve_ErrorNotFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            return
        }
        context.sharedContext.openResolvedUrl(.peer(peer._asPeer(), navigation), context: context, urlContext: .generic, navigationController: (controller?.navigationController as? NavigationController), forceExternal: false, forceUpdate: false, openPeer: { (peer, navigation) in
            switch navigation {
                case let .chat(_, subject, peekData):
                    if let navigationController = controller?.navigationController as? NavigationController {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .always, peekData: peekData))
                    }
                case .info:
                    let peerSignal: Signal<EnginePeer?, NoError>
                    peerSignal = context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)
                    )
                    navigateDisposable.set((peerSignal |> take(1) |> deliverOnMainQueue).start(next: { peer in
                        if let controller = controller, let peer = peer {
                            Task { @MainActor [weak controller] in
                                context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: controller, push: { [weak controller] infoController in
                                    (controller?.navigationController as? NavigationController)?.pushViewController(infoController)
                                })
                            }
                        }
                    }))
                case let .withBotStartPayload(botStart):
                    if let navigationController = controller?.navigationController as? NavigationController {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botStart: botStart, keepStack: .always))
                    }
                case let .withAttachBot(attachBotStart):
                    if let navigationController = controller?.navigationController as? NavigationController {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
                    }
                case let .withBotApp(botAppStart):
                    if let navigationController = controller?.navigationController as? NavigationController {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botAppStart: botAppStart))
                    }
                default:
                    break
            }
        },
        sendFile: nil,
        sendSticker: nil,
        sendEmoji: nil,
        requestMessageActionUrlAuth: nil,
        joinVoiceChat: nil,
        present: presentImpl, dismissInput: {}, contentContext: nil, progress: nil, completion: nil)
    }
    
    let openLinkImpl: (String) -> Void = { [weak controller] url in
        navigateDisposable.set((context.sharedContext.resolveUrl(context: context, peerId: peerId, url: url, skipUrlAuth: true) |> deliverOnMainQueue).start(next: { result in
            if let controller = controller {
                switch result {
                    case let .externalUrl(url):
                        context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: controller.navigationController as? NavigationController, dismissInput: {
                        })
                    case let .peer(peer, navigation):
                        openResolvedPeerImpl(peer.flatMap(EnginePeer.init), navigation)
                    case let .botStart(peer, payload):
                        openResolvedPeerImpl(EnginePeer(peer), .withBotStartPayload(ChatControllerInitialBotStart(payload: payload, behavior: .interactive)))
                    case let .channelMessage(peer, messageId, timecode):
                        if let navigationController = controller.navigationController as? NavigationController {
                            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(EnginePeer(peer)), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: timecode, setupReply: false)))
                        }
                    case let .replyThreadMessage(replyThreadMessage, messageId):
                        if replyThreadMessage.isMonoforumPost {
                            // A monoforum sublist is keyed by a packed `PeerId`, so it has no root message id: `effectiveMessageId`
                            // would clamp the thread id into `Int32` and `openMessageReplies` would then rediscover a thread from a
                            // message that does not exist. The resolver already produced the thread, so navigate with it directly.
                            if let navigationController = controller.navigationController as? NavigationController {
                                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .replyThread(replyThreadMessage), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always))
                            }
                        } else if let navigationController = controller.navigationController as? NavigationController, let effectiveMessageId = replyThreadMessage.effectiveMessageId {
                            // The resolver already fetched a comment thread, so it is only preloaded; a forum topic's resolved thread
                            // carries no read state and is opened as before.
                            let _ = ChatControllerImpl.openMessageReplies(context: context, navigationController: navigationController, present: { [weak controller] c, a in
                                controller?.present(c, in: .window(.root), with: a)
                            }, messageId: effectiveMessageId, isChannelPost: replyThreadMessage.isChannelPost, atMessage: messageId, displayModalProgress: true, resolvedThread: replyThreadMessage.isForumPost ? nil : replyThreadMessage).start()
                        }
                    case let .replyThread(messageId):
                        if let navigationController = controller.navigationController as? NavigationController {
                            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: messageId.peerId, threadId: Int64(messageId.id), messageId: nil, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .always, animated: true).start()
                        }
                    case let .stickerPack(name, _):
                        let packReference: StickerPackReference = .name(name)
                        controller.present(StickerPackScreen(context: context, mainStickerPack: packReference, stickerPacks: [packReference], parentNavigationController: controller.navigationController as? NavigationController), in: .window(.root))
                    case let .instantView(webPage, anchor):
                        let sourceLocation = InstantPageSourceLocation(userLocation: peerId.flatMap(MediaResourceUserLocation.peer) ?? .other, peerType: .group)
                        let browserController = context.sharedContext.makeInstantPageController(context: context, webPage: webPage, anchor: anchor, sourceLocation: sourceLocation)
                        (controller.navigationController as? NavigationController)?.pushViewController(browserController, animated: true)
                    case .boost, .chatFolder, .join, .invoice, .proxy, .sendGrams, .walletStaking, .noPaidMessagesToken:
                        if let navigationController = controller.navigationController as? NavigationController {
                            openResolvedUrlImpl(result, context: context, urlContext: peerId.flatMap { .chat(peerId: $0, message: nil, updatedPresentationData: nil) } ?? .generic, navigationController: navigationController, forceExternal: false, forceUpdate: false, openPeer: { peer, navigateToPeer in
                                openResolvedPeerImpl(peer, navigateToPeer)
                            }, sendFile: nil, sendSticker: nil, sendEmoji: nil, joinVoiceChat: nil, present: { c, a in
                                controller.present(c, in: .window(.root), with: a)
                            }, dismissInput: {}, contentContext: nil, progress: Promise(), completion: nil)
                        }
                    default:
                        break
                }
            }
        }))
    }
    
    let openPeerMentionImpl: (String) -> Void = { mention in
        navigateDisposable.set((context.engine.peers.resolvePeerByName(name: mention, referrer: nil, ageLimit: 10)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(result) = result else {
                return .complete()
            }
            return .single(result)
        }
        |> deliverOnMainQueue).start(next: { peer in
            openResolvedPeerImpl(peer, .default)
        }))
    }
    
    switch action {
        case .tap:
            switch itemLink {
                case .url(let url, var concealed):
                    let (parsedString, parsedConcealed) = parseUrl(url: url, wasConcealed: false)
                    // A login part hides the host the link opens (see `externalUrlWithLoginPart`).
                    let loginPartUrl = externalUrlWithLoginPart(url)
                    if parsedConcealed || loginPartUrl != nil {
                        concealed = true
                    }
                    
                    if concealed {
                        // For a login part the prompt shows the host the link really opens. The external-URL opener
                        // asks about such a link as well, so accepting it here tells the opener it has been confirmed.
                        var rawDisplayUrl: String = loginPartUrl.map { urlRemovingLoginPart($0).absoluteString } ?? parsedString
                        let maxLength = 180
                        if rawDisplayUrl.count > maxLength {
                            rawDisplayUrl = String(rawDisplayUrl[..<rawDisplayUrl.index(rawDisplayUrl.startIndex, offsetBy: maxLength - 2)]) + "..."
                        }
                        var displayUrl = rawDisplayUrl
                        displayUrl = displayUrl.replacingOccurrences(of: "\u{202e}", with: "")
                        controller.present(textAlertController(context: context, title: nil, text: presentationData.strings.Generic_OpenHiddenLinkAlert(displayUrl).string, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_No, action: {}), TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Yes, action: {
                            if let loginPartUrl {
                                noteLoginPartConfirmed(loginPartUrl)
                            }
                            openLinkImpl(url)
                        })]), in: .window(.root))
                    } else {
                        openLinkImpl(url)
                    }
                case let .mention(mention):
                    openPeerMentionImpl(mention)
                case let .hashtag(_, hashtag):
                    if let peerId = peerId {
                        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                            if let peer {
                                return .single(peer)
                            } else {
                                return .never()
                            }
                        }
                        let _ = (peerSignal
                        |> deliverOnMainQueue).start(next: { peer in
                            let searchController = HashtagSearchController(context: context, peer: peer, query: hashtag)
                            (controller.navigationController as? NavigationController)?.pushViewController(searchController)
                        })
                    }
            }
        case .longTap:
            let presentMenu: ([ContextMenuItem]) -> Void = { items in
                let referenceView: UIView = sourceView ?? controller.view
                let referenceRect: CGRect
                if let sourceView, let sourceRect {
                    referenceRect = sourceRect.intersects(sourceView.bounds) ? sourceRect : sourceView.bounds
                } else if let sourceView {
                    referenceRect = sourceView.bounds
                } else {
                    referenceRect = CGRect(origin: CGPoint(x: controller.view.bounds.midX, y: controller.view.bounds.midY), size: CGSize())
                }
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .reference(TextLinkContextReferenceContentSource(sourceView: referenceView, sourceRect: referenceRect)),
                    items: .single(ContextController.Items(content: .list(items))),
                    gesture: nil
                )
                controller.presentInGlobalOverlay(contextController)
            }
            switch itemLink {
                case let .url(url, _):
                    let canOpenIn = availableOpenInOptions(context: context, item: .url(url: url)).count > 1
                    let openText = canOpenIn ? presentationData.strings.Conversation_FileOpenIn : presentationData.strings.Conversation_LinkDialogOpen
                    let (displayUrl, _) = parseUrl(url: url, wasConcealed: false)
                    var items: [ContextMenuItem] = []
                    items.append(.action(ContextMenuActionItem(text: displayUrlRevealingLoginPart(url) ?? displayUrl, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: nil as ((ContextMenuActionItem.Action) -> Void)?)))
                    items.append(.separator)
                    items.append(.action(ContextMenuActionItem(text: openText, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        openLinkImpl(url)
                    })))
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.ShareMenu_CopyShareLink, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        UIPasteboard.general.string = url
                        
                        let content: UndoOverlayContent
                        if url.hasPrefix("tel:") {
                            content = .copy(text: presentationData.strings.Conversation_PhoneCopied)
                        } else if url.hasPrefix("mailto:") {
                            content = .copy(text: presentationData.strings.Conversation_EmailCopied)
                        } else {
                            content = .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied)
                        }
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        controller.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })))
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_AddToReadingList, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        if let link = URL(string: url) {
                            let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                        }
                    })))
                    presentMenu(items)
                case let .mention(mention):
                    var items: [ContextMenuItem] = []
                    items.append(.action(ContextMenuActionItem(text: mention, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: nil as ((ContextMenuActionItem.Action) -> Void)?)))
                    items.append(.separator)
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogOpen, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/User"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        openPeerMentionImpl(mention)
                    })))
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogCopy, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        UIPasteboard.general.string = mention
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        controller.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_UsernameCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })))
                    presentMenu(items)
                case let .hashtag(_, hashtag):
                    var items: [ContextMenuItem] = []
                    items.append(.action(ContextMenuActionItem(text: hashtag, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: nil as ((ContextMenuActionItem.Action) -> Void)?)))
                    items.append(.separator)
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogOpen, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Search"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        let searchController = HashtagSearchController(context: context, peer: nil, query: hashtag)
                        (controller.navigationController as? NavigationController)?.pushViewController(searchController)
                    })))
                    items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_LinkDialogCopy, icon: { theme in
                        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
                    }, action: { _, f in
                        f(.default)
                        UIPasteboard.general.string = hashtag
                        
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        controller.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_HashtagCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })))
                    presentMenu(items)
            }
    }
}

private final class TextLinkContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    private let sourceRect: CGRect

    init(sourceView: UIView, sourceRect: CGRect) {
        self.sourceView = sourceView
        self.sourceRect = sourceRect
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        // The reference rect is the view's bounds inset by these insets: they narrow it down to the link.
        let bounds = self.sourceView.bounds
        let insets = UIEdgeInsets(top: self.sourceRect.minY - bounds.minY, left: self.sourceRect.minX - bounds.minX, bottom: bounds.maxY - self.sourceRect.maxY, right: bounds.maxX - self.sourceRect.maxX)
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, insets: insets)
    }
}
