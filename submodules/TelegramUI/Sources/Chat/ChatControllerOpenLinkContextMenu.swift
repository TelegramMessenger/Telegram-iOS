import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import Display
import ContextUI
import UndoUI
import AccountContext
import BrowserUI
import ChatMessageItemView
import ChatMessageItemCommon
import MessageUI
import ChatControllerInteraction
import TelegramUIPreferences
import UrlEscaping
import UrlWhitelist
import OpenInExternalAppUI
import SafariServices
import TelegramPresentationData
import HashtagSearchUI

private struct ChatLinkOpenMode {
    let shouldOpenInApp: Bool
}

private enum ChatLinkReverseOpenTarget {
    case inApp
    case externalBrowser
    
    func title(strings: PresentationStrings) -> String {
        switch self {
        case .inApp:
            return strings.WebBrowser_Exception_OpenInApp
        case .externalBrowser:
            return strings.WebBrowser_Exception_OpenInBrowser
        }
    }
    
    var openExternalBrowser: Bool {
        switch self {
        case .inApp:
            return false
        case .externalBrowser:
            return true
        }
    }
}

private func chatLinkContextMenuCanonicalUrl(from url: String) -> URL? {
    var urlWithScheme = url
    if !url.contains("://") && !url.hasPrefix("mailto:") {
        urlWithScheme = "http://" + url
    }
    if let parsed = URL(string: urlWithScheme) {
        return parsed
    } else if let encoded = (urlWithScheme as NSString).addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) {
        return URL(string: encoded)
    }
    return nil
}

private func chatLinkContextMenuOpenMode(context: AccountContext, url: String) -> Signal<ChatLinkOpenMode?, NoError> {
    let lowercasedUrl = url.lowercased()
    if lowercasedUrl.hasPrefix("mailto:") || lowercasedUrl.hasPrefix("tel:") || lowercasedUrl.hasPrefix("calshow:") {
        return .single(nil)
    }

    guard let parsedUrl = chatLinkContextMenuCanonicalUrl(from: url) else {
        return .single(nil)
    }

    let scheme = (parsedUrl.scheme ?? "").lowercased()
    guard scheme == "http" || scheme == "https" || scheme == "tonsite" else {
        return .single(nil)
    }

    let host = parsedUrl.host?.lowercased() ?? ""
    if host.isEmpty {
        return .single(nil)
    }
    if host == "t.me" || host == "telegram.me" || host == "telegram.dog" {
        return .single(nil)
    }
    if host.hasSuffix(".ton") || scheme.hasPrefix("tonsite") {
        return .single(nil)
    }

    return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.webBrowserSettings))
    |> take(1)
    |> map { accountSettingsEntry -> ChatLinkOpenMode? in
        let accountSettings = accountSettingsEntry?.get(AccountWebBrowserSettings.self) ?? AccountWebBrowserSettings.defaultSettings
        let normalizedHost = ".\(host)"
        let exceptions = accountSettings.openExternalBrowser ? accountSettings.inAppExceptions : accountSettings.externalExceptions
        var isExceptedDomain = false
        for exception in exceptions {
            if normalizedHost.hasSuffix(".\(exception.domain.lowercased())") {
                isExceptedDomain = true
                break
            }
        }

        let shouldOpenInApp: Bool
        if accountSettings.openExternalBrowser {
            shouldOpenInApp = isExceptedDomain
        } else {
            shouldOpenInApp = !isExceptedDomain
        }
        return ChatLinkOpenMode(shouldOpenInApp: shouldOpenInApp)
    }
}

/// What a link's long-press menu needs from the screen it shows over: the chat's (`ChatControllerImpl`), or the screen
/// of a feed row's bubble (News: `ChatMessageFeedLinkMenu`, `openChatMessageFeedLongTap`).
struct ChatLinkContextMenuHost {
    let context: AccountContext
    let presentationData: PresentationData
    /// The peer whose message holds the link: the reverse open's confirmation is asked for it.
    let peerId: EnginePeer.Id?
    /// The menu's Open.
    let openUrl: (String) -> Void
    /// What the reverse open opens when the link is no web page.
    let openResolved: (_ result: ResolvedUrl, _ forceExternal: Bool, _ concealed: Bool) -> Void
    /// The reverse open's confirmation was accepted and the link resolved: it opens now.
    let willOpenResolved: (ResolvedUrl) -> Void
    let present: (ViewController, PresentationContextType) -> Void
    let navigationController: () -> NavigationController?
    let dismissInput: () -> Void
    /// Holds the reverse open in progress (its confirmation, the link's resolution).
    let navigationActionDisposable: MetaDisposable
}

/// The menu's other way of opening a link (Open in Browser / Open in App, `chatLinkContextMenuOpenMode`): always
/// confirmed, with the choice to keep opening the link's domain that way, then opened there.
private func presentChatLinkReverseOpen(host: ChatLinkContextMenuHost, url: String, target: ChatLinkReverseOpenTarget) {
    let context = host.context
    let presentationData = host.presentationData
    var exceptionAdded = false
    let disposable = context.sharedContext.openUserGeneratedUrl(
        context: context,
        peerId: host.peerId,
        url: url,
        webpage: nil,
        concealed: false,
        forceConcealed: true,
        skipUrlAuth: false,
        skipConcealedAlert: false,
        forceDark: false,
        present: { c in
            host.present(c, .window(.root))
        },
        openResolved: { result in
            host.willOpenResolved(result)
            switch target {
            case .inApp:
                if case let .externalUrl(resolvedUrl) = result, let navigationController = host.navigationController() {
                    host.dismissInput()
                    let controller = BrowserScreen(context: context, subject: .webPage(url: resolvedUrl))
                    navigationController.pushViewController(controller)
                    
                    if exceptionAdded {
                        Queue.mainQueue().after(0.5) {
                            let tooltipScreen = UndoOverlayController(
                                presentationData: presentationData,
                                content: .actionSucceeded(title: presentationData.strings.WebBrowser_ExceptionAdded_Title, text: presentationData.strings.WebBrowser_ExceptionAdded_Text, cancel: "", destructive: false),
                                elevatedLayout: false,
                                animateInAsReplacement: false,
                                action: { _ in
                                    return false
                                }
                            )
                            controller.present(tooltipScreen, in: .current)
                        }
                    }
                } else {
                    host.openResolved(result, false, true)
                }
            case .externalBrowser:
                if case .externalUrl = result {
                    let _ = (context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.webBrowserSettings])
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { sharedData in
                        host.dismissInput()

                        let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.webBrowserSettings]?.get(WebBrowserSettings.self) ?? WebBrowserSettings.defaultSettings
                        var defaultWebBrowser = settings.defaultWebBrowser
                        if defaultWebBrowser == nil || defaultWebBrowser == "inApp" || defaultWebBrowser == "inAppSafari" {
                            defaultWebBrowser = "safari"
                        }

                        let targetUrl = chatLinkContextMenuCanonicalUrl(from: url)?.absoluteString ?? url
                        let openInOptions = availableOpenInOptions(context: context, item: .url(url: targetUrl))
                        if let option = openInOptions.first(where: { $0.identifier == defaultWebBrowser }) {
                            if case let .openUrl(openInUrl) = option.action() {
                                context.sharedContext.applicationBindings.openUrl(openInUrl)
                            } else {
                                context.sharedContext.applicationBindings.openUrl(targetUrl)
                            }
                        } else {
                            context.sharedContext.applicationBindings.openUrl(targetUrl)
                        }
                    })
                } else {
                    host.openResolved(result, true, false)
                }
            }
        },
        progress: nil,
        alertDisplayUpdated: nil,
        concealedAlertOption: OpenUserGeneratedUrlConcealedAlertOption(title: target.title(strings: presentationData.strings), action: {
            let _ = toggleWebBrowserSettingsException(
                postbox: context.account.postbox,
                network: context.account.network,
                openExternalBrowser: target.openExternalBrowser,
                delete: false,
                url: url
            ).startStandalone()
            
            exceptionAdded = true
        })
    )
    host.navigationActionDisposable.set(disposable)
}

/// The menu a long press on a link in a message opens, over the link lifted out of its bubble (`source`): Open, the
/// other way of opening it (by the account's browser settings), Copy Link (Copy Email) and Add to Reading List.
func makeChatLinkContextMenu(host: ChatLinkContextMenuHost, url: String, source: ContextContentSource, recognizer: TapLongTapOrDoubleTapGestureRecognizer?) -> ContextController {
    let presentationData = host.presentationData
    var (cleanUrl, _) = parseUrl(url: url, wasConcealed: false)
    var canAddToReadingList = true

    var isEmail = false
    let mailtoString = "mailto:"
    let openText = presentationData.strings.Conversation_LinkDialogOpen
    var copyText = presentationData.strings.Conversation_ContextMenuCopyLink
    if cleanUrl.hasPrefix(mailtoString) {
        canAddToReadingList = false
        cleanUrl = String(cleanUrl[cleanUrl.index(cleanUrl.startIndex, offsetBy: mailtoString.distance(from: mailtoString.startIndex, to: mailtoString.endIndex))...])
        copyText = presentationData.strings.Conversation_ContextMenuCopyEmail
        isEmail = true
    }

    let gesture: ContextGesture? = nil

    let itemsSignal = chatLinkContextMenuOpenMode(context: host.context, url: url)
    |> deliverOnMainQueue
    |> map { openMode -> ContextController.Items in
        var items: [ContextMenuItem] = []

        items.append(
            .action(ContextMenuActionItem(text: openText, icon: { theme in return generateTintedImage(image: openMode?.shouldOpenInApp == true ? UIImage(bundleImageName: "Chat/Context Menu/Browser") : UIImage(bundleImageName: "Chat/Context Menu/Globe"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                f(.default)

                host.openUrl(url)
            }))
        )

        if let openMode {
            let reverseText = openMode.shouldOpenInApp ? presentationData.strings.Chat_ContextMenu_OpenInBrowser : presentationData.strings.Chat_ContextMenu_OpenInApp
            items.append(
                .action(ContextMenuActionItem(text: reverseText, icon: { theme in return generateTintedImage(image: openMode.shouldOpenInApp ? UIImage(bundleImageName: "Chat/Context Menu/Globe") : UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)

                    if openMode.shouldOpenInApp {
                        presentChatLinkReverseOpen(host: host, url: url, target: .externalBrowser)
                    } else {
                        presentChatLinkReverseOpen(host: host, url: url, target: .inApp)
                    }
                }))
            )
        }

        items.append(
            .action(ContextMenuActionItem(text: copyText, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                f(.default)

                UIPasteboard.general.string = cleanUrl

                host.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: isEmail ? presentationData.strings.Conversation_EmailCopied : presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), .current)
            }))
        )

        if canAddToReadingList {
            items.append(
                .action(ContextMenuActionItem(text: presentationData.strings.Conversation_AddToReadingList, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)

                    if let link = URL(string: url) {
                        let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                    }
                }))
            )
        }

        return ContextController.Items(content: .list(items))
    }

    return makeContextController(presentationData: presentationData, source: source, items: itemsSignal, recognizer: recognizer, gesture: gesture, disableScreenshots: false)
}

/// A long press in a feed row's bubble (News, `makeChatMessageFeedItem`): on a link, a mention, a hashtag or a phone
/// number, the chat's menu for it over the screen the row is in (`ChatMessageFeedItemActions.linkMenu`), the entity
/// lifted out of the bubble and kept inside the list's viewport. A link's Open is the row's own open of the link, a
/// mention's open the row's open of a peer. Nothing else the bubble long-presses opens a menu in a feed (a bank card, a
/// date, a timecode, a TON address, a bot command), and the node the bubble lifted for one is removed.
func openChatMessageFeedLongTap(context: AccountContext, actions: ChatMessageFeedItemActions, action: ChatControllerInteractionLongTapAction, params: ChatControllerInteraction.LongTapParams?) {
    guard let params else {
        return
    }
    guard let linkMenu = actions.linkMenu, let message = params.message, let contentNode = params.contentNode, linkMenu.controller()?.window != nil else {
        params.contentNode?.removeFromSupernode()
        return
    }
    let source: ContextContentSource = .extracted(ChatMessageLinkContextExtractedContentSource(contentNode: contentNode, contentAreaInScreenSpace: {
        return linkMenu.contentAreaInScreenSpace()
    }))
    /// Presents a menu over the window of the screen the row is in, if it is still there.
    let presentMenu: (ContextController) -> Void = { menu in
        guard let window = linkMenu.controller()?.window else {
            contentNode.removeFromSupernode()
            return
        }
        menu.dismissed = {
            linkMenu.isOpenUpdated(false)
        }
        window.presentInGlobalOverlay(menu)
        linkMenu.isOpenUpdated(true)
    }
    /// A menu of items built once the entity's peer is known (a mention's, a phone number's): the entity shows its
    /// progress meanwhile, as in a chat.
    let presentMenuItems: ([ContextMenuItem]) -> Void = { items in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentMenu(makeContextController(presentationData: presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: params.gesture, gesture: nil, disableScreenshots: false))
    }

    switch action {
    case let .url(url):
        let host = ChatLinkContextMenuHost(
            context: context,
            presentationData: context.sharedContext.currentPresentationData.with { $0 },
            peerId: message.id.peerId,
            openUrl: { url in
                actions.openUrl(url)
            },
            openResolved: { result, forceExternal, _ in
                linkMenu.openResolved(result, forceExternal)
            },
            willOpenResolved: { result in
                linkMenu.willOpenResolved(result)
            },
            present: { c, presentationContext in
                linkMenu.present(c, presentationContext)
            },
            navigationController: {
                return linkMenu.controller()?.navigationController as? NavigationController
            },
            dismissInput: {
            },
            navigationActionDisposable: linkMenu.navigationActionDisposable
        )
        presentMenu(makeChatLinkContextMenu(host: host, url: url, source: source, recognizer: params.gesture))
    case let .mention(username):
        params.progress?.set(.single(true))
        let _ = (chatMentionContextMenuPeer(context: context, username: username, peerId: nil)
        |> deliverOnMainQueue).start(next: { peer in
            params.progress?.set(.single(false))
            presentMenuItems(chatMentionContextMenuItems(host: chatMessageFeedEntityContextMenuHost(context: context, actions: actions, linkMenu: linkMenu, message: message), username: username, peer: peer))
        })
    case let .peerMention(peerId, username):
        params.progress?.set(.single(true))
        let _ = (chatMentionContextMenuPeer(context: context, username: username, peerId: peerId)
        |> deliverOnMainQueue).start(next: { peer in
            params.progress?.set(.single(false))
            presentMenuItems(chatMentionContextMenuItems(host: chatMessageFeedEntityContextMenuHost(context: context, actions: actions, linkMenu: linkMenu, message: message), username: username, peer: peer))
        })
    case let .hashtag(hashtag):
        presentMenuItems(chatHashtagContextMenuItems(host: chatMessageFeedEntityContextMenuHost(context: context, actions: actions, linkMenu: linkMenu, message: message), hashtag: hashtag))
    case let .phone(number):
        params.progress?.set(.single(true))
        let _ = (context.engine.peers.resolvePeerByPhone(phone: number)
        |> deliverOnMainQueue).start(next: { peer in
            params.progress?.set(.single(false))
            presentMenuItems(chatPhoneContextMenuItems(host: chatMessageFeedEntityContextMenuHost(context: context, actions: actions, linkMenu: linkMenu, message: message), number: number, peer: peer))
        })
    case .command, .timecode, .bankCard, .tonAddress, .date:
        contentNode.removeFromSupernode()
    }
}

/// The screen of a feed row's bubble as the host of a mention's, a hashtag's or a phone number's menu: a chat opens as
/// the row opens a peer (`ChatMessageFeedItemActions.openPeer`), a profile, a hashtag's search and Add to Contacts'
/// options are pushed on its navigation, calls are the account's, the toasts its own (`ChatMessageFeedLinkMenu.present`).
private func chatMessageFeedEntityContextMenuHost(context: AccountContext, actions: ChatMessageFeedItemActions, linkMenu: ChatMessageFeedLinkMenu, message: EngineRawMessage) -> ChatEntityContextMenuHost {
    let push: (ViewController) -> Void = { c in
        (linkMenu.controller()?.navigationController as? NavigationController)?.pushViewController(c)
    }
    let postPeer = message.peers[message.id.peerId].flatMap(EnginePeer.init)
    return ChatEntityContextMenuHost(
        context: context,
        presentationData: context.sharedContext.currentPresentationData.with { $0 },
        openPeer: { peer, navigation in
            switch navigation {
            case .info:
                Task { @MainActor in
                    guard let profile = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil) else {
                        return
                    }
                    push(profile)
                }
            default:
                actions.openPeer(peer)
            }
        },
        callPeer: { peerId, isVideo in
            context.requestCall(peerId: peerId, isVideo: isVideo, completion: {})
        },
        openUrl: { url in
            context.sharedContext.applicationBindings.openUrl(url)
        },
        openHashtag: { hashtag in
            // As a chat's Search in a channel: the channel's posts, and public posts when the channel is public.
            var publicPosts = false
            if case let .channel(channel) = postPeer, case .broadcast = channel.info, !(channel.addressName ?? "").isEmpty {
                publicPosts = true
            }
            push(HashtagSearchController(context: context, peer: postPeer, query: hashtag, mode: .generic, publicPosts: publicPosts))
        },
        inviteToTelegram: { numbers in
            ChatMessageFeedInviteComposer.present(numbers: numbers, presentationData: context.sharedContext.currentPresentationData.with { $0 }, from: linkMenu.controller())
        },
        present: { c, presentationContext in
            linkMenu.present(c, presentationContext)
        },
        parentController: {
            return linkMenu.controller()
        },
        push: push
    )
}

/// Invite to Telegram outside a chat: the system's message composer with the invite text, kept until it is closed
/// (the composer holds its delegate weakly; a chat is its own).
private final class ChatMessageFeedInviteComposer: NSObject, MFMessageComposeViewControllerDelegate {
    private static var current: ChatMessageFeedInviteComposer?

    static func present(numbers: [String], presentationData: PresentationData, from controller: ViewController?) {
        guard MFMessageComposeViewController.canSendText(), let window = controller?.view.window else {
            return
        }
        let delegate = ChatMessageFeedInviteComposer()
        let composer = MFMessageComposeViewController()
        composer.messageComposeDelegate = delegate
        composer.recipients = Array(Set(numbers))
        let url = presentationData.strings.InviteText_URL
        composer.body = presentationData.strings.InviteText_SingleContact(url).string
        ChatMessageFeedInviteComposer.current = delegate
        window.rootViewController?.present(composer, animated: true)
    }

    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true, completion: nil)
        ChatMessageFeedInviteComposer.current = nil
    }
}

extension ChatControllerImpl {
    private func linkContextMenuHost() -> ChatLinkContextMenuHost {
        return ChatLinkContextMenuHost(
            context: self.context,
            presentationData: self.presentationData,
            peerId: self.contentData?.state.peerView?.peerId,
            openUrl: { [weak self] url in
                self?.openUrl(url, concealed: false)
            },
            openResolved: { [weak self] result, forceExternal, concealed in
                self?.openResolved(result: result, sourceMessageId: nil, forceExternal: forceExternal, concealed: concealed)
            },
            willOpenResolved: { _ in
            },
            present: { [weak self] c, presentationContext in
                self?.present(c, in: presentationContext)
            },
            navigationController: { [weak self] in
                return self?.effectiveNavigationController
            },
            dismissInput: { [weak self] in
                self?.chatDisplayNode.dismissInput()
            },
            navigationActionDisposable: self.navigationActionDisposable
        )
    }

    func openLinkContextMenu(url: String, params: ChatControllerInteraction.LongTapParams) -> Void {
        guard let message = params.message, let contentNode = params.contentNode else {
            var (cleanUrl, _) = parseUrl(url: url, wasConcealed: false)
            var canAddToReadingList = true
            let mailtoString = "mailto:"
            let telString = "tel:"
            var openText = self.presentationData.strings.Conversation_LinkDialogOpen
            var phoneNumber: String?

            var isPhoneNumber = false
            var isEmail = false
            var hasOpenAction = true

            if cleanUrl.hasPrefix(mailtoString) {
                canAddToReadingList = false
                cleanUrl = String(cleanUrl[cleanUrl.index(cleanUrl.startIndex, offsetBy: mailtoString.distance(from: mailtoString.startIndex, to: mailtoString.endIndex))...])
                isEmail = true
            } else if cleanUrl.hasPrefix(telString) {
                canAddToReadingList = false
                phoneNumber = String(cleanUrl[cleanUrl.index(cleanUrl.startIndex, offsetBy: telString.distance(from: telString.startIndex, to: telString.endIndex))...])
                cleanUrl = phoneNumber!
                openText = self.presentationData.strings.UserInfo_PhoneCall
                isPhoneNumber = true

                if cleanUrl.hasPrefix("+888") {
                    hasOpenAction = false
                }
            }

            // Anchor the menu on the long-pressed message, or at the press location; a caller that passes neither
            // (e.g. the bot info item) still gets the action sheet.
            let anchorSource: ContextContentSource?
            if let messageNode = params.messageNode {
                anchorSource = .reference(ChatControllerContextReferenceContentSource(controller: self, sourceView: messageNode.view, insets: .zero))
            } else if let gesture = params.gesture, let view = gesture.view {
                anchorSource = .location(ChatMessageContextLocationContentSource(controller: self, location: view.convert(gesture.location(in: view), to: nil)))
            } else {
                anchorSource = nil
            }

            let _ = (chatLinkContextMenuOpenMode(context: self.context, url: url)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] openMode in
                guard let self else {
                    return
                }

                if let anchorSource {
                    var items: [ContextMenuItem] = []
                    if hasOpenAction {
                        items.append(.action(ContextMenuActionItem(text: openText, icon: { theme in return generateTintedImage(image: isPhoneNumber ? UIImage(bundleImageName: "Chat/Context Menu/PhoneCall") : (openMode?.shouldOpenInApp == false ? UIImage(bundleImageName: "Chat/Context Menu/Globe") : UIImage(bundleImageName: "Chat/Context Menu/Browser")), color: theme.contextMenu.primaryColor) }, action: { [weak self] _, f in
                            f(.default)
                            self?.openUrl(url, concealed: false)
                        })))

                        if let openMode {
                            let reverseText = openMode.shouldOpenInApp ? self.presentationData.strings.Chat_ContextMenu_OpenInBrowser : self.presentationData.strings.Chat_ContextMenu_OpenInApp
                            items.append(.action(ContextMenuActionItem(text: reverseText, icon: { theme in return generateTintedImage(image: openMode.shouldOpenInApp ? UIImage(bundleImageName: "Chat/Context Menu/Globe") : UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor) }, action: { [weak self] _, f in
                                f(.default)
                                guard let self else {
                                    return
                                }
                                if openMode.shouldOpenInApp {
                                    presentChatLinkReverseOpen(host: self.linkContextMenuHost(), url: url, target: .externalBrowser)
                                } else {
                                    presentChatLinkReverseOpen(host: self.linkContextMenuHost(), url: url, target: .inApp)
                                }
                            })))
                        }
                    }
                    if let phoneNumber = phoneNumber {
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Conversation_AddContact, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/AddUser"), color: theme.contextMenu.primaryColor) }, action: { [weak self] _, f in
                            f(.default)
                            if let strongSelf = self {
                                strongSelf.controllerInteraction?.addContact(phoneNumber)
                            }
                        })))
                    }
                    items.append(.action(ContextMenuActionItem(text: canAddToReadingList ? self.presentationData.strings.ShareMenu_CopyShareLink : self.presentationData.strings.Conversation_ContextMenuCopy, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { [weak self] _, f in
                        f(.default)
                        guard let self else {
                            return
                        }
                        UIPasteboard.general.string = cleanUrl

                        let content: UndoOverlayContent
                        if isPhoneNumber {
                            content = .copy(text: self.presentationData.strings.Conversation_PhoneCopied)
                        } else if isEmail {
                            content = .copy(text: self.presentationData.strings.Conversation_EmailCopied)
                        } else if canAddToReadingList {
                            content = .linkCopied(title: nil, text: self.presentationData.strings.Conversation_LinkCopied)
                        } else {
                            content = .copy(text: self.presentationData.strings.Conversation_TextCopied)
                        }
                        self.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })))
                    if canAddToReadingList {
                        items.append(.action(ContextMenuActionItem(text: self.presentationData.strings.Conversation_AddToReadingList, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                            f(.default)
                            if let link = URL(string: url) {
                                let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                            }
                        })))
                    }
                    self.chatDisplayNode.dismissInput()
                    let controller = makeContextController(presentationData: self.presentationData, source: anchorSource, items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: nil, disableScreenshots: false)
                    self.window?.presentInGlobalOverlay(controller)
                    return
                }

                let actionSheet = ActionSheetController(presentationData: self.presentationData)
                var items: [ActionSheetItem] = []
                items.append(ActionSheetTextItem(title: displayUrlRevealingLoginPart(url) ?? cleanUrl))
                if hasOpenAction {
                    items.append(ActionSheetButtonItem(title: openText, color: .accent, action: { [weak self, weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        self?.openUrl(url, concealed: false)
                    }))

                    if let openMode {
                        let reverseText = openMode.shouldOpenInApp ? self.presentationData.strings.Chat_ContextMenu_OpenInBrowser : self.presentationData.strings.Chat_ContextMenu_OpenInApp
                        items.append(ActionSheetButtonItem(title: reverseText, color: .accent, action: { [weak self, weak actionSheet] in
                            actionSheet?.dismissAnimated()
                            guard let self else {
                                return
                            }
                            if openMode.shouldOpenInApp {
                                presentChatLinkReverseOpen(host: self.linkContextMenuHost(), url: url, target: .externalBrowser)
                            } else {
                                presentChatLinkReverseOpen(host: self.linkContextMenuHost(), url: url, target: .inApp)
                            }
                        }))
                    }
                }
                if let phoneNumber = phoneNumber {
                    items.append(ActionSheetButtonItem(title: self.presentationData.strings.Conversation_AddContact, color: .accent, action: { [weak self, weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        if let strongSelf = self {
                            strongSelf.controllerInteraction?.addContact(phoneNumber)
                        }
                    }))
                }
                items.append(ActionSheetButtonItem(title: canAddToReadingList ? self.presentationData.strings.ShareMenu_CopyShareLink : self.presentationData.strings.Conversation_ContextMenuCopy, color: .accent, action: { [weak actionSheet, weak self] in
                    actionSheet?.dismissAnimated()
                    guard let self else {
                        return
                    }
                    UIPasteboard.general.string = cleanUrl

                    let content: UndoOverlayContent
                    if isPhoneNumber {
                        content = .copy(text: self.presentationData.strings.Conversation_PhoneCopied)
                    } else if isEmail {
                        content = .copy(text: self.presentationData.strings.Conversation_EmailCopied)
                    } else if canAddToReadingList {
                        content = .linkCopied(title: nil, text: self.presentationData.strings.Conversation_LinkCopied)
                    } else {
                        content = .copy(text: self.presentationData.strings.Conversation_TextCopied)
                    }
                    self.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                }))
                if canAddToReadingList {
                    items.append(ActionSheetButtonItem(title: self.presentationData.strings.Conversation_AddToReadingList, color: .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        if let link = URL(string: url) {
                            let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
                        }
                    }))
                }
                actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: self.presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                    })
                ])])
                self.chatDisplayNode.dismissInput()
                self.present(actionSheet, in: .window(.root))
            })

            return
        }

        guard self.chatDisplayNode.historyNode.messageGroupInCurrentHistoryView(message.id) != nil else {
            return
        }

        let source: ContextContentSource = .extracted(ChatMessageLinkContextExtractedContentSource(chatNode: self.chatDisplayNode, contentNode: contentNode))

        self.canReadHistory.set(false)

        let controller = makeChatLinkContextMenu(host: self.linkContextMenuHost(), url: url, source: source, recognizer: params.gesture)
        controller.dismissed = { [weak self] in
            self?.canReadHistory.set(true)
        }

        self.window?.presentInGlobalOverlay(controller)
    }
}
