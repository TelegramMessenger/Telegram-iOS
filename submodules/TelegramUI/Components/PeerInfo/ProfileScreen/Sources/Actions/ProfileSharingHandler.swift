import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import UndoUI
import PhoneNumberFormat
import Pasteboard
import TranslateUI
import TextProcessingScreen
import ChatRichTextEditorComposer
import ProfileModel
import LocationUI

/// Sharing and copying the user (report I §3 item 3, §4): Share Contact, the phone's collectible and `tel:`, the
/// username's share sheet and collectible, the QR code, every row's Copy, and the bio's Translate. Ported from today's
/// Share Contact item, `openPhone`, `openUsername`, `openQrCode` and the rows' context menus.
final class ProfileSharingHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .copyBusinessHours:
            self.copyBusinessHours()
        case .openLocation:
            self.openLocation()
        case .copyLocation:
            if let address = (self.environment.data?.cachedData as? CachedUserData)?.businessLocation?.address, !address.isEmpty {
                UIPasteboard.general.string = address
                self.copyToast(self.environment.presentationData.strings.MyProfile_ToastLocationCopied)
            }
        case let .openVerificationLink(url):
            // Today's: an external URL, opened as a link from a generic context.
            let environment = self.environment
            if let navigationController = environment.navigationController {
                environment.context.sharedContext.openExternalUrl(context: environment.context, urlContext: .generic, url: url, forceExternal: false, presentationData: environment.presentationData, navigationController: navigationController, dismissInput: {})
            }
        case .shareContact:
            self.shareContact()
        case .openPhoneCollectible:
            self.openPhoneCollectible()
        case .phoneCall:
            self.openPhoneCall()
        case .copyPhone:
            self.copyPhone()
        case .shareTopicLink:
            // Today's `openUsername(linkText, true)`: the link shared (a username's collectible info when it has one).
            if let link = self.topicLink {
                self.openUsername(link, isMainUsername: true)
            }
        case .copyTopicLink:
            if let link = self.topicLink {
                UIPasteboard.general.string = link
                self.environment.toast(.linkCopied(title: nil, text: self.environment.presentationData.strings.Conversation_LinkCopied))
            }
        case .shareUsername:
            if let username = self.environment.userPeer?.addressName {
                self.openUsername(username, isMainUsername: true)
            }
        case let .openAdditionalUsername(username):
            self.openUsername(username, isMainUsername: false)
        case .copyUsername:
            self.copyUsername()
        case .copyGroupLink:
            self.copyGroupLink()
        case .showQrCode:
            self.openQrCode()
        case .copyBirthday:
            self.copyBirthday()
        case .copyBio:
            self.copyBio()
        case .translateBio:
            self.translateBio()
        case .copyNote:
            self.copyNote()
        case let .shareLink(url):
            // Today's `openShareLink`: the share sheet for a link (a gift collection's).
            self.presentLinkShare(url: url, collectibleItemInfo: nil)
        case .shareBot:
            // Today's `openShareBot`: the bot's t.me link.
            if case let .user(user) = self.environment.userPeer, let username = user.addressName {
                self.presentLinkShare(url: "https://t.me/\(username)", collectibleItemInfo: nil)
            }
        default:
            return false
        }
        return true
    }

    private var cachedUserData: CachedUserData? {
        return self.environment.data?.cachedData as? CachedUserData
    }

    private func copyToast(_ text: String) {
        self.environment.toast(.copy(text: text))
    }

    // MARK: - Contact

    /// The share sheet with the user's contact card; the "forwarded to …" toast names where it went.
    private func shareContact() {
        let environment = self.environment
        let context = environment.context
        guard case let .user(user) = environment.userPeer, let phone = user.phone else {
            return
        }
        let contact = TelegramMediaContact(firstName: user.firstName ?? "", lastName: user.lastName ?? "", phoneNumber: phone, peerId: user.id, vCardData: nil)
        let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .media(.standalone(media: contact), nil), updatedPresentationData: environment.updatedPresentationData, completed: { [weak environment] peerIds in
            environment?.presentForwardedToast(peerIds: peerIds, subject: .contact)
        }))
        environment.present(shareController, in: .window(.root))
    }

    // MARK: - Phone

    /// An anonymous (+888) number's collectible screen, or fragment.com when it has none (today's `openPhone` tap and
    /// the anonymous number's tip). The lookup is for the user (a secret chat's user).
    private func openPhoneCollectible() {
        let environment = self.environment
        let context = environment.context
        guard case let .user(user) = environment.userPeer, let phone = user.phone else {
            return
        }
        let _ = (context.sharedContext.makeCollectibleItemInfoScreenInitialData(context: context, peerId: user.id, subject: .phoneNumber(phone))
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
            guard let environment else {
                return
            }
            if let initialData {
                environment.controller?.view.endEditing(true)
                environment.push(context.sharedContext.makeCollectibleItemInfoScreen(context: context, initialData: initialData))
            } else {
                context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://fragment.com/numbers", forceExternal: true, presentationData: environment.presentationData, navigationController: nil, dismissInput: {})
            }
        })
    }

    private func openPhoneCall() {
        let environment = self.environment
        guard case let .user(user) = environment.userPeer, let phone = user.phone else {
            return
        }
        let number = formatPhoneNumber(context: environment.context, number: phone).replacingOccurrences(of: " ", with: "")
        environment.context.sharedContext.applicationBindings.openUrl("tel:\(number)")
    }

    /// The business's location on today's map screen: a stand-in message with the location as its venue (today's
    /// `openLocation`).
    private func openLocation() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer, let businessLocation = (environment.data?.cachedData as? CachedUserData)?.businessLocation, let coordinates = businessLocation.coordinates else {
            return
        }
        let presentationData = environment.presentationData
        let map = TelegramMediaMap(latitude: coordinates.latitude, longitude: coordinates.longitude, heading: nil, accuracyRadius: nil, venue: MapVenue(title: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), address: businessLocation.address, provider: nil, id: nil, type: nil), liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
        let params = LocationViewParams(sendLiveLocation: { _ in
        }, stopLiveLocation: { _ in
        }, openUrl: { url in
            context.sharedContext.applicationBindings.openUrl(url)
        }, openPeer: { _ in
        }, showAll: false)
        let message = EngineMessage(stableId: 0, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: 0, id: 0), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: [.geo(map)], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        environment.push(LocationViewController(context: context, updatedPresentationData: environment.updatedPresentationData, subject: message, params: params))
    }

    /// Every day's hours, in the zone the row shows (today's Copy ignores the row's switch: not ported).
    private func copyBusinessHours() {
        let environment = self.environment
        guard let businessHours = (environment.data?.cachedData as? CachedUserData)?.businessHours else {
            return
        }
        UIPasteboard.general.string = profileBusinessHoursTextToCopy(businessHours: businessHours, presentationData: environment.presentationData, displayLocalTimezone: environment.businessHoursShowsLocalTime)
        self.copyToast(environment.presentationData.strings.MyProfile_ToastHoursCopied)
    }

    private func copyPhone() {
        let environment = self.environment
        guard case let .user(user) = environment.userPeer, let phone = user.phone else {
            return
        }
        UIPasteboard.general.string = formatPhoneNumber(context: environment.context, number: phone)
        self.copyToast(environment.presentationData.strings.Conversation_PhoneCopied)
    }

    // MARK: - Username

    /// The share sheet for a link: Copy toasts, a share names the chats it went to.
    private func presentLinkShare(url: String, collectibleItemInfo: TelegramCollectibleItemInfo?) {
        let environment = self.environment
        let context = environment.context
        let shareController = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url(url), updatedPresentationData: environment.updatedPresentationData, collectibleItemInfo: collectibleItemInfo, actionCompleted: { [weak environment] in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            environment?.controller?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        }, completed: { [weak environment] peerIds in
            environment?.presentForwardedToast(peerIds: peerIds, subject: .link)
        }))
        environment.controller?.view.endEditing(true)
        environment.present(shareController, in: .window(.root))
    }

    /// Today's `openUsername`: a collectible username's lookup first; the main username opens its share sheet (with the
    /// collectible's info), another one its collectible screen, or its share sheet when it is no collectible.
    private func openUsername(_ value: String, isMainUsername: Bool) {
        let environment = self.environment
        let context = environment.context
        let url = value.hasPrefix("https://") ? value : "https://t.me/\(value)"
        let openShare: (TelegramCollectibleItemInfo?) -> Void = { [weak self] collectibleItemInfo in
            self?.presentLinkShare(url: url, collectibleItemInfo: collectibleItemInfo)
        }
        guard let pathComponents = URL(string: url)?.pathComponents, pathComponents.count >= 2, !pathComponents[1].isEmpty, let peerId = environment.peerId(for: .user) else {
            openShare(nil)
            return
        }
        let _ = (context.sharedContext.makeCollectibleItemInfoScreenInitialData(context: context, peerId: peerId, subject: .username(pathComponents[1]))
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
            guard let environment else {
                return
            }
            if let initialData {
                if isMainUsername {
                    openShare(initialData.collectibleItemInfo)
                } else {
                    environment.controller?.view.endEditing(true)
                    environment.push(context.sharedContext.makeCollectibleItemInfoScreen(context: context, initialData: initialData))
                }
            } else {
                openShare(nil)
            }
        })
    }

    private func copyUsername() {
        guard let username = self.environment.userPeer?.addressName else {
            return
        }
        UIPasteboard.general.string = "@\(username)"
        self.copyToast(self.environment.presentationData.strings.Conversation_UsernameCopied)
    }

    /// Today's `openQrCode` for a user: the chat's QR screen, pushed.
    private func openQrCode() {
        let environment = self.environment
        guard let peer = environment.userPeer else {
            return
        }
        environment.push(environment.context.sharedContext.makeChatQrCodeScreen(context: environment.context, peer: peer, threadId: environment.threadId, temporary: false))
    }

    // MARK: - Birthday, bio, note

    /// The date without the age (today's `stringForCompactBirthday`).
    private func copyBirthday() {
        guard let birthday = self.cachedUserData?.birthday else {
            return
        }
        let strings = self.environment.presentationData.strings
        UIPasteboard.general.string = stringForCompactBirthday(birthday, strings: strings)
        self.copyToast(strings.MyProfile_ToastBirthdayCopied)
    }

    /// A forum topic's link (slice 5d, `profileTopicLink`).
    private var topicLink: String? {
        guard let threadId = self.environment.threadId, case let .channel(channel) = self.environment.data?.peer else {
            return nil
        }
        return profileTopicLink(username: channel.addressName, channelId: channel.id.id._internalGetInt64Value(), threadId: threadId)
    }

    /// A group's or channel's link (today's `openPeerInfoContextMenu(.link(customLink: nil))`): `https://t.me/<name>` and
    /// "Link copied".
    private func copyGroupLink() {
        let environment = self.environment
        guard let username = environment.data?.peer?.addressName else {
            return
        }
        UIPasteboard.general.string = "https://t.me/\(username)"
        environment.toast(.linkCopied(title: nil, text: environment.presentationData.strings.Conversation_LinkCopied))
    }

    /// The about of a user, a group or a channel (today's `openBioContextMenu` reads each kind's cached data).
    private var aboutText: String? {
        let cachedData = self.environment.data?.cachedData
        if let cachedData = cachedData as? CachedUserData {
            return cachedData.about
        } else if let cachedData = cachedData as? CachedChannelData {
            return cachedData.about
        } else if let cachedData = cachedData as? CachedGroupData {
            return cachedData.about
        }
        return nil
    }

    private func copyBio() {
        guard let about = self.aboutText, !about.isEmpty else {
            return
        }
        UIPasteboard.general.string = about
        let strings = self.environment.presentationData.strings
        if case .user = self.environment.data?.peer {
            self.copyToast(strings.MyProfile_ToastBioCopied)
        } else {
            self.copyToast(strings.ChannelProfile_ToastAboutCopied)
        }
    }

    /// The text-processing sheet translating the bio from its detected language (its initializer is async: it loads the
    /// styles first).
    private func translateBio() {
        let environment = self.environment
        let context = environment.context
        guard let about = self.aboutText, !about.isEmpty else {
            return
        }
        let translationSettings = environment.translationSettings
        let (_, language) = canTranslateText(context: context, text: about, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages)
        Task { @MainActor [weak environment] in
            guard let environment, let parentController = environment.controller else {
                return
            }
            let presentationData = environment.presentationData
            let controller = await TextProcessingScreen(
                context: context,
                mode: .translate(fromLanguage: language, applyResult: nil),
                inputText: .plain(text: about, entities: []),
                copyResult: { [weak parentController] text in
                    storeComposedRichMessageInPasteboard(text)
                    parentController?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                },
                translateChat: nil
            )
            parentController.present(controller, in: .window(.root))
        }
    }

    /// The note with its formatting (today's `storeMessageTextInPasteboard` with the note's entities).
    private func copyNote() {
        guard let note = self.cachedUserData?.note, !note.text.isEmpty else {
            return
        }
        storeMessageTextInPasteboard(note.text, entities: note.entities)
        self.copyToast(self.environment.presentationData.strings.PeerInfo_ToastNoteCopied)
    }
}
