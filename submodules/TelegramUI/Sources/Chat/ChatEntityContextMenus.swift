import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Display
import ContextUI
import UndoUI
import AccountContext
import AvatarNode
import PeerInfoUI
import TelegramPresentationData

/// What the long-press menus of a mention, a hashtag and a phone number need from the screen they show over: the chat's
/// (`ChatControllerImpl`), or the screen of a feed row's bubble (News: `openChatMessageFeedLongTap`).
struct ChatEntityContextMenuHost {
    let context: AccountContext
    let presentationData: PresentationData
    /// Send Message / Open Group / Open Channel (`.chat`) and the peer's row (`.info`).
    let openPeer: (EnginePeer, ChatControllerInteractionNavigateToPeer) -> Void
    /// Telegram Voice Call (false) / Video Call (true).
    let callPeer: (EnginePeer.Id, Bool) -> Void
    /// Call via Carrier: a `tel:` link.
    let openUrl: (String) -> Void
    /// A hashtag's Search.
    let openHashtag: (String) -> Void
    /// Invite to Telegram: the system's message composer.
    let inviteToTelegram: ([String]) -> Void
    /// The Copy toasts (`.current`).
    let present: (ViewController, PresentationContextType) -> Void
    /// Add to Contacts' options are pushed over it.
    let parentController: () -> ViewController?
    let push: (ViewController) -> Void
}

/// The peer a mention's menu is for: the mentioned peer, or the one the username resolves to (nil: not on Telegram).
func chatMentionContextMenuPeer(context: AccountContext, username: String, peerId: EnginePeer.Id?) -> Signal<EnginePeer?, NoError> {
    if let peerId {
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    } else {
        return context.engine.peers.resolvePeerByName(name: username, referrer: nil)
        |> mapToSignal { value -> Signal<EnginePeer?, NoError> in
            switch value {
            case .progress:
                return .complete()
            case let .result(result):
                return .single(result)
            }
        }
    }
}

/// The peer's row closing a mention's or a phone number's menu: its avatar, name and View Profile.
private func chatEntityContextMenuPeerItem(host: ChatEntityContextMenuHost, peer: EnginePeer) -> ContextMenuItem {
    let presentationData = host.presentationData
    let avatarSize = CGSize(width: 28.0, height: 28.0)
    let avatarSignal = peerAvatarCompleteImage(account: host.context.account, peer: peer, size: avatarSize)

    let subtitle = NSMutableAttributedString(string: presentationData.strings.Chat_Context_Phone_ViewProfile + " >")
    if let range = subtitle.string.range(of: ">"), let arrowImage = UIImage(bundleImageName: "Item List/InlineTextRightArrow") {
        subtitle.addAttribute(.attachment, value: arrowImage, range: NSRange(range, in: subtitle.string))
        subtitle.addAttribute(.baselineOffset, value: 1.0, range: NSRange(range, in: subtitle.string))
    }

    return .action(ContextMenuActionItem(text: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), textLayout: .secondLineWithAttributedValue(subtitle), icon: { theme in return nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: avatarSignal), iconPosition: .left, action: { _, f in
        f(.default)
        host.openPeer(peer, .info(ChatControllerInteractionNavigateToPeer.InfoParams(ignoreInSavedMessages: true)))
    }))
}

/// A mention's menu: Send Message (a user) or Open Group / Open Channel, Copy Username, and the peer's row, or "not on
/// Telegram" when the username resolves to nobody.
func chatMentionContextMenuItems(host: ChatEntityContextMenuHost, username: String, peer: EnginePeer?) -> [ContextMenuItem] {
    let presentationData = host.presentationData
    var items: [ContextMenuItem] = []
    if let peer {
        if case .user = peer {
            items.append(
                .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Username_SendMessage, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/MessageBubble"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    host.openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                }))
            )
        } else {
            var isGroup = true
            if case let .channel(channel) = peer, case .broadcast = channel.info {
                isGroup = false
            }

            let openTitle: String
            let openIcon: UIImage?

            if isGroup {
                openTitle = presentationData.strings.Chat_Context_Username_OpenGroup
                openIcon = UIImage(bundleImageName: "Chat/Context Menu/Groups")
            } else {
                openTitle = presentationData.strings.Chat_Context_Username_OpenChannel
                openIcon = UIImage(bundleImageName: "Chat/Context Menu/Channels")
            }
            items.append(
                .action(ContextMenuActionItem(text: openTitle, icon: { theme in return generateTintedImage(image: openIcon, color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    host.openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                }))
            )
        }
    }

    items.append(
        .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Username_Copy, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { _, f in
            f(.default)

            UIPasteboard.general.string = username

            host.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_UsernameCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), .current)
        }))
    )

    items.append(.separator)
    if let peer {
        items.append(chatEntityContextMenuPeerItem(host: host, peer: peer))
    } else {
        let emptyAction: ((ContextMenuActionItem.Action) -> Void)? = nil
        items.append(
            .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Username_NotOnTelegram, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: emptyAction))
        )
    }
    return items
}

/// A hashtag's menu: Search and Copy Hashtag.
func chatHashtagContextMenuItems(host: ChatEntityContextMenuHost, hashtag: String) -> [ContextMenuItem] {
    let presentationData = host.presentationData
    var items: [ContextMenuItem] = []

    items.append(
        .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Hashtag_Search, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Search"), color: theme.contextMenu.primaryColor) }, action: { _, f in
            f(.default)
            host.openHashtag(hashtag)
        }))
    )

    items.append(
        .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Hashtag_Copy, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { _, f in
            f(.default)

            UIPasteboard.general.string = hashtag

            host.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_HashtagCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), .current)
        }))
    )
    return items
}

/// A phone number's menu: Add to Contacts; Send Message and Telegram calls for a peer with the number (none for the
/// account's own), Invite to Telegram otherwise; Call via Carrier (not for +888 numbers); Copy Number; and the peer's
/// row, or "not on Telegram".
func chatPhoneContextMenuItems(host: ChatEntityContextMenuHost, number: String, peer: EnginePeer?) -> [ContextMenuItem] {
    let context = host.context
    let presentationData = host.presentationData

    var firstName = ""
    var lastName = ""
    let phoneNumber: String
    if let peer, case let .user(user) = peer, let phone = user.phone {
        phoneNumber = "+\(phone)"
    } else {
        phoneNumber = number
    }

    if case let .user(user) = peer {
        firstName = user.firstName ?? ""
        lastName = user.lastName ?? ""
    }

    var items: [ContextMenuItem] = []
    items.append(
        .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_AddToContacts, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/AddUser"), color: theme.contextMenu.primaryColor) }, action: { c, _ in
            guard let c, let parentController = host.parentController() else {
                return
            }
            let basicData = DeviceContactBasicData(firstName: firstName, lastName: lastName, phoneNumbers: [
                DeviceContactPhoneNumberData(label: "", value: phoneNumber)
            ])
            let contactData = DeviceContactExtendedData(basicData: basicData, middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: "")

            pushContactContextOptionsController(context: context, contextController: c, presentationData: presentationData, peer: peer, contactData: contactData, parentController: parentController, push: { c in
                host.push(c)
            })
        }))
    )
    items.append(.separator)
    if let peer {
        if peer.id == context.account.peerId {

        } else {
            items.append(
                .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_SendMessage, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/MessageBubble"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    host.openPeer(peer, .chat(textInputState: nil, subject: nil, peekData: nil))
                }))
            )
            items.append(
                .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_TelegramVoiceCall, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Call"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    host.callPeer(peer.id, false)
                }))
            )
            items.append(
                .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_TelegramVideoCall, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/VideoCall"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    host.callPeer(peer.id, true)
                }))
            )
        }
    } else {
        items.append(
            .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_InviteToTelegram, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Telegram"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                f(.default)
                host.inviteToTelegram([number])
            }))
        )
    }
    if number.hasPrefix("+888") {

    } else {
        items.append(
            .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_CallViaCarrier, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/PhoneCall"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                f(.default)
                host.openUrl("tel:\(phoneNumber)")
            }))
        )
    }

    items.append(
        .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_CopyNumber, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor) }, action: { _, f in
            f(.default)

            UIPasteboard.general.string = number

            host.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_PhoneCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), .current)
        }))
    )

    items.append(.separator)
    if let peer {
        items.append(chatEntityContextMenuPeerItem(host: host, peer: peer))
    } else {
        let emptyAction: ((ContextMenuActionItem.Action) -> Void)? = nil
        items.append(
            .action(ContextMenuActionItem(text: presentationData.strings.Chat_Context_Phone_NotOnTelegram, textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: emptyAction))
        )
    }
    return items
}
