import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AvatarNode
import PresentationDataUtils
import OverlayStatusController
import TelegramCallsUI
import CreateExternalMediaStreamScreen
import ProfileModel

/// A group's Voice Chat button (slice 5b, M §2): today's `PeerInfoScreenCallActions.swift`, ported. An active call is
/// joined (the account's default display-as peer, else a picker); otherwise the options menu: Display As (with more than
/// one peer to speak as), Create, Schedule, and an external stream for those who manage calls. The other header buttons
/// dim while its menu is open, as today's.
final class ProfileGroupCallHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let actionDisposable = MetaDisposable()
    /// The peers the account may speak as, fetched when the screen opens as today's (`PeerInfoScreen.swift:2500-2502`):
    /// the cache is refetched from the network once three minutes old, which would hold the menu back on a tap.
    private let displayAsPeersPromise = Promise<[FoundPeer]>()

    init(environment: ProfileActionEnvironment, peerId: EnginePeer.Id) {
        self.environment = environment
        if [Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel].contains(peerId.namespace) {
            self.displayAsPeersPromise.set(environment.context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId))
        }
    }

    deinit {
        self.actionDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        guard case .groupVoiceChat = action else {
            return false
        }
        var sourceView: UIView?
        var gesture: ContextGesture?
        if case let .button(_, view, buttonGesture) = source {
            sourceView = view
            gesture = buttonGesture
        }
        self.requestVoiceChat(sourceView: sourceView, gesture: gesture)
        return true
    }

    private var peerId: EnginePeer.Id? {
        return self.environment.data?.peer?.id
    }

    /// Today's `requestCall` for a group (`:17-45`). A long press's gesture goes on to the menu; every path that shows
    /// none cancels it.
    private func requestVoiceChat(sourceView: UIView?, gesture: ContextGesture?) {
        let environment = self.environment
        guard !environment.presentAccountFrozenInfoIfNeeded(), let peerId = self.peerId else {
            gesture?.cancel()
            return
        }
        var defaultJoinAsPeerId: EnginePeer.Id?
        var activeCall: EngineGroupCallDescription?
        if let cachedData = environment.data?.cachedData as? CachedChannelData {
            defaultJoinAsPeerId = cachedData.callJoinPeerId
            activeCall = cachedData.activeCall.flatMap(EngineGroupCallDescription.init)
        } else if let cachedData = environment.data?.cachedData as? CachedGroupData {
            defaultJoinAsPeerId = cachedData.callJoinPeerId
            activeCall = cachedData.activeCall.flatMap(EngineGroupCallDescription.init)
        } else {
            // Today's: a tap before the cached data does nothing (M §11 item 17).
            gesture?.cancel()
            return
        }
        if let activeCall {
            if defaultJoinAsPeerId != nil || activeCall.isStream == true {
                // Joined at once (a stream never asks for a peer to speak as): no menu. Joining while already in a call
                // shows no menu either; the press then ends with the finger, as today's (which never cancels).
                gesture?.cancel()
            }
            environment.context.joinGroupCall(peerId: peerId, invite: nil, requestJoinAsPeerId: { [weak self] completion in
                if let defaultJoinAsPeerId {
                    completion(defaultJoinAsPeerId)
                } else {
                    self?.openDisplayAsSelection(completion: { joinAsPeerId in
                        completion(joinAsPeerId)
                    }, sourceView: sourceView, gesture: gesture, contextController: nil, result: nil, backAction: nil)
                }
            }, activeCall: activeCall)
        } else {
            self.openOptions(defaultJoinAsPeerId: defaultJoinAsPeerId, sourceView: sourceView, gesture: gesture, contextController: nil)
        }
    }

    /// The account and the peers it may speak as (today's `displayAsPeersPromise`, the cached list).
    private func displayAsPeers() -> Signal<[FoundPeer], NoError> {
        let context = self.environment.context
        let currentAccountPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
            if let peer {
                return .single(peer)
            } else {
                return .never()
            }
        }
        return combineLatest(queue: Queue.mainQueue(), currentAccountPeer, self.displayAsPeersPromise.get() |> take(1))
        |> map { accountPeer, availablePeers -> [FoundPeer] in
            return [FoundPeer(peer: accountPeer, subscribers: nil)] + availablePeers
        }
    }

    /// Today's `openVoiceChatDisplayAsPeerSelection` (`:144-260`).
    private func openDisplayAsSelection(completion: @escaping (EnginePeer.Id) -> Void, sourceView: UIView?, gesture: ContextGesture?, contextController: ContextControllerProtocol?, result: ((ContextMenuActionResult) -> Void)?, backAction: ((ContextControllerProtocol) -> Void)?) {
        let dismissOnSelection = contextController == nil
        let _ = (self.displayAsPeers()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peers in
            guard let self else {
                if contextController == nil {
                    gesture?.cancel()
                }
                return
            }
            let environment = self.environment
            let context = environment.context
            let strings = environment.presentationData.strings
            if peers.count == 1, let peer = peers.first {
                result?(.dismissWithoutContent)
                if contextController == nil {
                    gesture?.cancel()
                }
                completion(peer.peer.id)
                return
            }
            var items: [ContextMenuItem] = []
            var isGroup = false
            for peer in peers {
                if case .legacyGroup = peer.peer {
                    isGroup = true
                    break
                } else if case let .channel(channel) = peer.peer, case .group = channel.info {
                    isGroup = true
                    break
                }
            }
            items.append(.custom(VoiceChatInfoContextItem(text: isGroup ? strings.VoiceChat_DisplayAsInfoGroup : strings.VoiceChat_DisplayAsInfo, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Call/Context Menu/Accounts"), color: theme.actionSheet.primaryTextColor)
            }), true))
            for peer in peers {
                var subtitle: String?
                if peer.peer.id.namespace == Namespaces.Peer.CloudUser {
                    subtitle = strings.VoiceChat_PersonalAccount
                } else if let subscribers = peer.subscribers {
                    if case let .channel(channel) = peer.peer, case .broadcast = channel.info {
                        subtitle = strings.Conversation_StatusSubscribers(subscribers)
                    } else {
                        subtitle = strings.Conversation_StatusMembers(subscribers)
                    }
                }
                let avatarSize = CGSize(width: 28.0, height: 28.0)
                let avatarSignal = peerAvatarCompleteImage(account: context.account, peer: peer.peer, size: avatarSize)
                items.append(.action(ContextMenuActionItem(text: peer.peer.displayTitle(strings: strings, displayOrder: environment.presentationData.nameDisplayOrder), textLayout: subtitle.flatMap { .secondLineWithValue($0) } ?? .singleLine, icon: { _ in nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: avatarSignal), action: { _, f in
                    if dismissOnSelection {
                        f(.dismissWithoutContent)
                    }
                    completion(peer.peer.id)
                })))
                if peer.peer.id.namespace == Namespaces.Peer.CloudUser {
                    items.append(.separator)
                }
            }
            if let backAction {
                items.append(.separator)
                items.append(.action(ContextMenuActionItem(text: strings.Common_Back, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.actionSheet.primaryTextColor)
                }, iconPosition: .left, action: { c, _ in
                    if let c {
                        backAction(c)
                    }
                })))
            }
            if let contextController {
                contextController.setItems(.single(ProfileGroupCallHandler.menuItems(items)), minHeight: nil, animated: true)
            } else {
                self.present(items: items, sourceView: sourceView, gesture: gesture)
            }
        })
    }

    /// Today's `openVoiceChatOptions` (`:262-377`).
    private func openOptions(defaultJoinAsPeerId: EnginePeer.Id?, sourceView: UIView?, gesture: ContextGesture?, contextController: ContextControllerProtocol?) {
        let environment = self.environment
        let context = environment.context
        guard let chatPeer = environment.data?.peer else {
            gesture?.cancel()
            return
        }
        let peerId = chatPeer.id
        let joinAsPeerId = defaultJoinAsPeerId ?? context.account.peerId
        let _ = (self.displayAsPeers()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peers in
            guard let self else {
                if contextController == nil {
                    gesture?.cancel()
                }
                return
            }
            let strings = self.environment.presentationData.strings
            var items: [ContextMenuItem] = []
            if peers.count > 1, let peer = peers.first(where: { $0.peer.id == joinAsPeerId }) {
                let avatarSize = CGSize(width: 28.0, height: 28.0)
                items.append(.action(ContextMenuActionItem(text: strings.VoiceChat_DisplayAs, textLayout: .secondLineWithValue(peer.peer.displayTitle(strings: strings, displayOrder: self.environment.presentationData.nameDisplayOrder)), icon: { _ in nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: peerAvatarCompleteImage(account: context.account, peer: peer.peer, size: avatarSize)), action: { [weak self] c, f in
                    self?.openDisplayAsSelection(completion: { [weak self] newJoinAsPeerId in
                        let _ = context.engine.calls.updateGroupCallJoinAsPeer(peerId: peerId, joinAs: newJoinAsPeerId).startStandalone()
                        self?.openOptions(defaultJoinAsPeerId: newJoinAsPeerId, sourceView: sourceView, gesture: nil, contextController: c)
                    }, sourceView: sourceView, gesture: gesture, contextController: c, result: f, backAction: { [weak self] c in
                        self?.openOptions(defaultJoinAsPeerId: defaultJoinAsPeerId, sourceView: sourceView, gesture: nil, contextController: c)
                    })
                })))
                items.append(.separator)
            }
            // A broadcast's are its Live Stream's (CA:308-328).
            var isBroadcast = false
            if case let .channel(channel) = chatPeer, case .broadcast = channel.info {
                isBroadcast = true
            }
            items.append(.action(ContextMenuActionItem(text: isBroadcast ? strings.ChannelInfo_CreateLiveStream : strings.ChannelInfo_CreateVoiceChat, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/VoiceChat"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)
                self?.createAndJoin(peerId: peerId, joinAsPeerId: joinAsPeerId)
            })))
            items.append(.action(ContextMenuActionItem(text: isBroadcast ? strings.ChannelInfo_ScheduleLiveStream : strings.ChannelInfo_ScheduleVoiceChat, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Schedule"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.dismissWithoutContent)
                guard let self, let controller = self.environment.controller, !self.environment.presentAccountFrozenInfoIfNeeded() else {
                    return
                }
                context.scheduleGroupCall(peerId: peerId, parentController: controller)
            })))
            var canCreateStream = false
            var credentialsPromise: Promise<GroupCallStreamCredentials>?
            switch chatPeer {
            case let .legacyGroup(group):
                if case .creator = group.role {
                    canCreateStream = true
                }
            case let .channel(channel):
                if channel.hasPermission(.manageCalls) {
                    canCreateStream = true
                    let promise = Promise<GroupCallStreamCredentials>()
                    promise.set(context.engine.calls.getGroupCallStreamCredentials(peerId: peerId, isLiveStream: false, revokePreviousCredentials: false) |> `catch` { _ -> Signal<GroupCallStreamCredentials, NoError> in
                        return .never()
                    })
                    credentialsPromise = promise
                }
            default:
                break
            }
            if canCreateStream {
                items.append(.action(ContextMenuActionItem(text: strings.ChannelInfo_CreateExternalStream, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/VoiceChat"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, f in
                    f(.dismissWithoutContent)
                    guard let self, !self.environment.presentAccountFrozenInfoIfNeeded() else {
                        return
                    }
                    self.environment.push(CreateExternalMediaStreamScreen(context: context, peerId: peerId, credentialsPromise: credentialsPromise, mode: .create(liveStream: false)))
                })))
            }
            if let contextController {
                contextController.setItems(.single(ProfileGroupCallHandler.menuItems(items)), minHeight: nil, animated: true)
            } else {
                self.present(items: items, sourceView: sourceView, gesture: gesture)
            }
        })
    }

    /// The menus' items, 20 pt wider than a standard menu: some names did not fit in it (the user, 2026-11-26).
    private static func menuItems(_ items: [ContextMenuItem]) -> ContextController.Items {
        var result = ContextController.Items(content: .list(items))
        result.listWidthIncrease = 20.0
        return result
    }

    /// The menu from the button, the other buttons dimmed until it closes.
    private func present(items: [ContextMenuItem], sourceView: UIView?, gesture: ContextGesture?) {
        guard let controller = self.environment.controller, let sourceView else {
            gesture?.cancel()
            return
        }
        // The button that opened it: a broadcast's Live Stream, else Voice Chat.
        var highlightedKind: ProfileButtonKind = .voiceChat
        if case let .channel(channel) = self.environment.data?.peer, case .broadcast = channel.info {
            highlightedKind = .liveStream
        }
        controller.setHeaderButtonHighlighted(highlightedKind)
        let contextController = makeContextController(presentationData: self.environment.presentationData, source: .reference(ProfileCallMenuReferenceSource(sourceView: sourceView)), items: .single(ProfileGroupCallHandler.menuItems(items)), gesture: gesture)
        contextController.dismissed = { [weak controller] in
            controller?.setHeaderButtonHighlighted(nil)
        }
        controller.presentInGlobalOverlay(contextController)
    }

    /// Today's `createAndJoinGroupCall` (`:80-142`): the call created behind a progress shown after 0.15 s, then joined;
    /// an error's alert.
    private func createAndJoin(peerId: EnginePeer.Id, joinAsPeerId: EnginePeer.Id?) {
        let environment = self.environment
        let context = environment.context
        guard !environment.presentAccountFrozenInfoIfNeeded(), context.sharedContext.callManager != nil else {
            return
        }
        var cancelImpl: (() -> Void)?
        let presentationData = environment.presentationData
        let progressSignal = Signal<Never, NoError> { [weak environment] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                cancelImpl?()
            }))
            environment?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        let createSignal = context.engine.calls.createGroupCall(peerId: peerId, title: nil, scheduleDate: nil, isExternalStream: false)
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        cancelImpl = { [weak self] in
            self?.actionDisposable.set(nil)
        }
        self.actionDisposable.set((createSignal
        |> deliverOnMainQueue).start(next: { info in
            context.joinGroupCall(peerId: peerId, invite: nil, requestJoinAsPeerId: { result in
                result(joinAsPeerId)
            }, activeCall: EngineGroupCallDescription(id: info.id, accessHash: info.accessHash, title: info.title, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: info.isStream))
        }, error: { [weak environment] error in
            guard let environment else {
                return
            }
            // Today's also ends edit mode here (the bar's Cancel, M §11 item 17), a slip not ported: the profile is not
            // editing when its Voice Chat button is tapped.
            let strings = environment.presentationData.strings
            let text: String
            switch error {
            case .generic, .scheduledTooLate:
                text = strings.Login_UnknownError
            case .anonymousNotAllowed:
                // A broadcast's (CA:133-136).
                if case let .channel(channel) = environment.data?.peer, case .broadcast = channel.info {
                    text = strings.LiveStream_AnonymousDisabledAlertText
                } else {
                    text = strings.VoiceChat_AnonymousDisabledAlertText
                }
            }
            environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
        }))
    }
}

private final class ProfileCallMenuReferenceSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
