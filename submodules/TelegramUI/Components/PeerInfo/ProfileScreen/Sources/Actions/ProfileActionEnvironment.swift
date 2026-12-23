import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatControllerInteraction
import ChatHistorySearchContainerNode
import UndoUI
import TelegramUIPreferences
import PeerInfoData
import PeerInfoPaneNode
import PeerInfoPanes
import ProfileModel

/// What the action handlers act through (spec §4.2.3): the account, the screen, its latest data and how it was entered.
/// Today's flows are extensions on `PeerInfoScreenNode` reading the same things; here they are ported into handlers
/// over this environment.
final class ProfileActionEnvironment {
    let context: AccountContext
    weak var controller: ProfileScreen?
    /// Another screen that hosts handlers over this environment (Settings v2's photo setup); the generic presentation
    /// helpers (`push`, `present`, `toast`, `navigationController`, `viewController`) use it when there is no profile.
    weak var hostController: ViewController?
    /// The root navigation, for a host that is off the screen while it acts: Settings v2 while another tab shows (a tab
    /// bar keeps only its shown tab in the hierarchy), accepting a chat's suggested photo or the chat list's photo
    /// suggestion. Today's falls back to its `parentController` there; nil: the host's own navigation only.
    weak var fallbackNavigationController: NavigationController?

    /// The screen the generic presentation helpers present from: the profile, else the host.
    var viewController: ViewController? {
        return self.controller ?? self.hostController
    }
    /// The screen's peer: a secret chat's own id, where the data's `peer` is its user.
    let chatPeerId: EnginePeer.Id
    let entry: ProfileEntry

    /// A forum topic's thread (slice 5d): its mute, search and QR are the thread's.
    var thread: ChatReplyThreadMessage? {
        if case let .forumTopic(thread) = self.entry {
            return thread
        }
        return nil
    }

    var threadId: Int64? {
        return self.thread?.threadId
    }
    /// The latest screen data and presentation data, set on every data update.
    var data: PeerInfoScreenData?
    var presentationData: PresentationData
    /// The account's translation settings (the bio's Translate reads its source language with them), set by the screen.
    var translationSettings: TranslationSettings = .defaultSettings
    /// The business hours row shows the device's time zone (its switch): Copy copies what it shows.
    var businessHoursShowsLocalTime = false
    /// Today's `activeActionDisposable`: the latest block or unblock request, replaced by the next.
    let activeActionDisposable = MetaDisposable()
    /// Today's `resolveUrlDisposable`: the latest link resolution a row's link started.
    let resolveUrlDisposable = MetaDisposable()
    /// Today's `resolvePeerByNameDisposable`: the latest mention or hashtag resolution the gallery started.
    let resolvePeerByNameDisposable = MetaDisposable()

    /// The tabs, once the page has made them.
    weak var paneContainer: PeerInfoPaneContainerNode?
    /// A forum root's topics with notification exceptions (today's `forumTopicNotificationExceptions`, slice 5b).
    var forumTopicNotificationExceptions: [EngineMessageHistoryThread.NotificationException] = []
    /// Today's screen `boostStatus` (`PeerInfoScreen.swift:2641-2657`): a broadcast's owner or admins, any group. Appearance
    /// takes it; a broadcast's Auto-Translate row is locked below its level (slice 6c).
    var channelBoostStatus: ChannelBoostStatus?
    /// The account's privacy settings (slice 7b, today's `privacySettings`): the data's own promise, so what a privacy screen
    /// writes back reaches My Profile's edit comments (7b review I2).
    var privacySettings = Promise<AccountPrivacySettings?>()
    /// The account's channels that may be its personal channel (today's `state.personalChannels`, fetched as My Profile
    /// appears); nil until fetched.
    var personalChannels: [TelegramAdminedPublicChannel]?

    /// Stores the boost status; a broadcast's page lays out again (its Auto-Translate row's lock reads it), no other's.
    func setChannelBoostStatus(_ status: ChannelBoostStatus?) {
        // The boosts screen echoes the status it was given at once.
        guard status != self.channelBoostStatus else {
            return
        }
        self.channelBoostStatus = status
        if case let .channel(channel) = self.data?.peer, case .broadcast = channel.info {
            self.controller?.relayoutPage()
        }
    }
    /// The in-profile search's results while it is open: a message opens from them first.
    weak var searchContentNode: ChatHistorySearchContainerNode?
    /// The in-profile search is open: a list row's menu offers no Select.
    var isSearching = false
    /// The one interaction the tabs read (`PeerInfoPaneContainerNode.chatControllerInteraction`), made by the screen in
    /// its init; its selection and hidden media are the screen's.
    var interaction: ChatControllerInteraction?

    /// `controller` is set by the screen once it exists (the screen makes its environment before `super.init`).
    init(context: AccountContext, chatPeerId: EnginePeer.Id, entry: ProfileEntry, presentationData: PresentationData) {
        self.context = context
        self.chatPeerId = chatPeerId
        self.entry = entry
        self.presentationData = presentationData
    }

    deinit {
        self.activeActionDisposable.dispose()
        self.resolveUrlDisposable.dispose()
        self.resolvePeerByNameDisposable.dispose()
    }

    /// The presentation data the screens a flow opens follow (the peer's chat theme applied, as the page's).
    var updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? {
        return self.controller?.paneUpdatedPresentationData
    }

    /// Today's `getUserPeer`: the screen's peer, fetched, or a secret chat's user.
    func fetchUserPeer() -> Signal<EnginePeer?, NoError> {
        let engine = self.context.engine
        return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.chatPeerId))
        |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
            guard let peer else {
                return .single(nil)
            }
            if case let .secretChat(secretChat) = peer {
                return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: secretChat.regularPeerId))
            } else {
                return .single(peer)
            }
        }
    }

    enum ForwardedSubject {
        /// Share Contact (`UserInfo_ContactForwardTooltip_*`).
        case contact
        /// A shared link (`UserInfo_LinkForwardTooltip_*`).
        case link
    }

    /// The one "forwarded to …" toast (spec §4.2.3; today written twice, for Share Contact and `openShareLink`): names
    /// the chats a share went to, and a share to Saved Messages opens it from the toast.
    func presentForwardedToast(peerIds: [EnginePeer.Id], subject: ForwardedSubject) {
        let context = self.context
        let _ = (context.engine.data.get(EngineDataList(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peerList in
            guard let self else {
                return
            }
            let peers = peerList.compactMap { $0 }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let strings = presentationData.strings
            let accountPeerId = context.account.peerId
            let name: (EnginePeer) -> String = { peer in
                return peer.id == accountPeerId ? strings.DialogList_SavedMessages : peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
            }

            let text: String
            var savedMessages = false
            if peerIds.count == 1, let peerId = peerIds.first, peerId == accountPeerId {
                savedMessages = true
                switch subject {
                case .contact:
                    text = strings.UserInfo_ContactForwardTooltip_SavedMessages_One
                case .link:
                    text = strings.UserInfo_LinkForwardTooltip_SavedMessages_One
                }
            } else if peers.count == 1, let peer = peers.first {
                switch subject {
                case .contact:
                    text = strings.UserInfo_ContactForwardTooltip_Chat_One(name(peer)).string
                case .link:
                    text = strings.UserInfo_LinkForwardTooltip_Chat_One(name(peer)).string
                }
            } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                switch subject {
                case .contact:
                    text = strings.UserInfo_ContactForwardTooltip_TwoChats_One(name(firstPeer), name(secondPeer)).string
                case .link:
                    text = strings.UserInfo_LinkForwardTooltip_TwoChats_One(name(firstPeer), name(secondPeer)).string
                }
            } else if let peer = peers.first {
                // Today's many-chats line names the first chat without the Saved Messages substitution.
                let peerName = peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
                switch subject {
                case .contact:
                    text = strings.UserInfo_ContactForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                case .link:
                    text = strings.UserInfo_LinkForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                }
            } else {
                text = ""
            }

            self.controller?.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] action in
                if savedMessages, action == .info, let self {
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId))
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        guard let self, let peer, let navigationController = self.navigationController else {
                            return
                        }
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), forceOpenChat: true))
                    })
                }
                return false
            }), in: .current)
        })
    }

    /// The profile's user (a secret chat's user).
    var userPeer: EnginePeer? {
        return self.data?.peer
    }

    /// The id an action acts on (report I §0): the user's, or the screen's own chat.
    func peerId(for target: ProfileActionTarget) -> EnginePeer.Id? {
        switch target {
        case .user:
            return self.data?.peer?.id
        case .chat:
            return self.chatPeerId
        }
    }

    /// The message a group or reaction entry came from: block and report pass it on.
    var sourceMessageId: EngineMessage.Id? {
        switch self.entry {
        case let .group(sourceMessageId):
            return sourceMessageId
        case let .reaction(messageId):
            return messageId
        default:
            return nil
        }
    }

    var reactionSourceMessageId: EngineMessage.Id? {
        if case let .reaction(messageId) = self.entry {
            return messageId
        }
        return nil
    }

    var navigationController: NavigationController? {
        return (self.viewController?.navigationController as? NavigationController) ?? self.fallbackNavigationController
    }

    /// The screen to present from: the host while it is in its navigation, else the root navigation's top screen.
    private var presentingController: ViewController? {
        if let viewController = self.viewController, viewController.navigationController != nil {
            return viewController
        }
        return (self.fallbackNavigationController?.topViewController as? ViewController) ?? self.viewController
    }

    func push(_ controller: ViewController) {
        if let viewController = self.viewController, viewController.navigationController != nil {
            viewController.push(controller)
        } else if let fallbackNavigationController = self.fallbackNavigationController {
            fallbackNavigationController.pushViewController(controller)
        } else {
            self.viewController?.push(controller)
        }
    }

    func present(_ controller: ViewController, in context: PresentationContextType = .window(.root)) {
        self.presentingController?.present(controller, in: context)
    }

    /// Today's toast form (report I §1).
    func toast(_ content: UndoOverlayContent, animateInAsReplacement: Bool = false, elevatedLayout: Bool = false, in context: PresentationContextType = .current, action: @escaping (UndoOverlayAction) -> Bool = { _ in false }) {
        self.presentingController?.present(UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: elevatedLayout, animateInAsReplacement: animateInAsReplacement, action: action), in: context)
    }

    /// The overlay form of `present` (a status spinner): over the screen on top of the navigation.
    func presentInGlobalOverlay(_ controller: ViewController) {
        if let topController = self.navigationController?.topViewController as? ViewController {
            topController.presentInGlobalOverlay(controller)
        } else {
            self.viewController?.presentInGlobalOverlay(controller)
        }
    }

    /// Today's frozen-account check (`PeerInfoScreenImpl.presentAccountFrozenInfoIfNeeded`, copied): a frozen account sees
    /// the freeze screen instead of the action.
    func presentAccountFrozenInfoIfNeeded(delay: Bool = false) -> Bool {
        if self.context.isFrozen {
            let present = { [weak self] in
                guard let self else {
                    return
                }
                self.push(self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context))
            }
            if delay {
                Queue.mainQueue().after(0.3) {
                    present()
                }
            } else {
                present()
            }
            return true
        }
        return false
    }
}
