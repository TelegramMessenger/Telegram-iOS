import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import UndoUI
import OldChannelsController
import PeerAllowedReactionsScreen
import StatisticsUI
import PremiumUI
import ProfileModel

/// A broadcast channel's own flows (slices 6a-6c): its direct messages from the Message button of a viewer without
/// `manageDirect` (today's `PeerInfoScreenPerformButtonAction.swift:25-41`; the card opens them as a personal channel).
final class ProfileChannelHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let joinDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()
    private var autoTranslateLockedDisposable: Disposable?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    deinit {
        self.joinDisposable.dispose()
        self.actionDisposable.dispose()
        self.autoTranslateLockedDisposable?.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .openDirectMessages:
            self.openDirectMessages()
        case .openDiscussion:
            self.openDiscussion()
        case let .joinSimilarChannel(peerId):
            self.joinSimilarChannel(peerId: EnginePeer.Id(peerId))
        case .openChannelReactions:
            self.openReactions()
        case .toggleChannelAutoTranslate:
            if case let .channel(channel) = self.environment.data?.peer {
                self.setAutoTranslate(isOn: !channel.flags.contains(.autoTranslateEnabled))
            }
        case let .setChannelAutoTranslate(isOn):
            self.setAutoTranslate(isOn: isOn)
        case .showChannelAutoTranslateLocked:
            if let peerId = self.environment.data?.peer?.id {
                self.displayAutoTranslateLocked(peerId: peerId)
            }
        case .openChannelDirectMessagesSettings:
            self.openDirectMessagesSettings()
        case .openChannelAffiliatePrograms:
            self.openAffiliatePrograms()
        default:
            return false
        }
        return true
    }

    // MARK: - Edit mode (slice 6c)

    /// Today's `editingOpenReactionsSetup`'s broadcast branch (`PeerInfoScreen.swift:4289-4300`): the new screen after its
    /// content's first value.
    private func openReactions() {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        let subscription = Promise<PeerAllowedReactionsScreen.Content>()
        subscription.set(PeerAllowedReactionsScreen.content(context: context, peerId: peerId))
        let _ = (subscription.get()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] content in
            environment?.push(PeerAllowedReactionsScreen(context: context, peerId: peerId, initialContent: content))
        })
    }

    /// Today's unlocked Auto-Translate switch (`PeerInfoProfileItems.swift:1294-1304`): `toggleAutoTranslation` at once. The
    /// row decides the lock (its facts); a locked switch performs `.showChannelAutoTranslateLocked` instead (6c review M1).
    private func setAutoTranslate(isOn: Bool) {
        let environment = self.environment
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        self.actionDisposable.set(environment.context.engine.peers.toggleAutoTranslation(peerId: peerId, enabled: isOn).startStrict())
    }

    /// Today's `displayAutoTranslateLocked` (`PeerInfoScreen.swift:4325-4347`): one at a time, the channel's and the
    /// account's boost status, then the boost levels for Auto-Translate (its Stats opens the boosts' tab).
    private func displayAutoTranslateLocked(peerId: EnginePeer.Id) {
        guard self.autoTranslateLockedDisposable == nil else {
            return
        }
        let environment = self.environment
        let context = environment.context
        self.autoTranslateLockedDisposable = combineLatest(
            queue: Queue.mainQueue(),
            context.engine.peers.getChannelBoostStatus(peerId: peerId),
            context.engine.peers.getMyBoostStatus()
        ).startStandalone(next: { [weak self, weak environment] boostStatus, myBoostStatus in
            guard let self else {
                return
            }
            self.autoTranslateLockedDisposable?.dispose()
            self.autoTranslateLockedDisposable = nil
            guard let environment, let boostStatus, let myBoostStatus else {
                return
            }
            let updatedPresentationData = environment.updatedPresentationData
            let boostController = context.sharedContext.makePremiumBoostLevelsController(context: context, peerId: peerId, subject: .autoTranslate, boostStatus: boostStatus, myBoostStatus: myBoostStatus, forceDark: false, openStats: { [weak environment] in
                environment?.push(channelStatsController(context: context, updatedPresentationData: updatedPresentationData, peerId: peerId, section: .boosts, boostStatus: boostStatus))
            })
            environment.push(boostController)
        })
    }

    /// Today's `editingOpenPostSuggestionsSetup` (`PeerInfoScreen.swift:4256-4270`): the settings screen, made async; it
    /// commits on its own back navigation.
    private func openDirectMessagesSettings() {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        Task { @MainActor [weak environment] in
            let screen = await context.sharedContext.makePostSuggestionsSettingsScreen(context: context, peerId: peerId)
            environment?.push(screen)
        }
    }

    /// Today's Affiliate Programs row (`PeerInfoScreen.swift:4023-4031`): the connected programs' setup.
    private func openAffiliatePrograms() {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        let _ = (context.sharedContext.makeAffiliateProgramSetupScreenInitialData(context: context, peerId: peerId, mode: .connectedPrograms)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] initialData in
            environment?.push(context.sharedContext.makeAffiliateProgramSetupScreen(context: context, initialData: initialData))
        })
    }

    /// Today's `joinChannel(peer:)` (`PeerInfoScreen.swift:6430-6470`) for a similar channel's preview: joined → a toast;
    /// a join web view; a request sent → its toast; too many channels → the old channels' screen, then again; else an alert.
    private func joinSimilarChannel(peerId: EnginePeer.Id) {
        let environment = self.environment
        let context = environment.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.join(peer: peer)
        })
    }

    private func join(peer: EnginePeer) {
        let environment = self.environment
        let context = environment.context
        self.joinDisposable.set((context.peerChannelMemberCategoriesContextsManager.join(engine: context.engine, peerId: peer.id, hash: nil)
        |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            guard let self else {
                return
            }
            let environment = self.environment
            let presentationData = environment.presentationData
            switch result {
            case .joined:
                environment.present(UndoOverlayController(presentationData: presentationData, content: .succeed(text: presentationData.strings.Chat_SimilarChannels_JoinedChannel(peer.compactDisplayTitle).string, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }))
            case let .webView(webView):
                if let controller = environment.controller {
                    context.sharedContext.openJoinChatWebView(context: context, parentController: controller, updatedPresentationData: environment.updatedPresentationData, webView: webView, chatTitle: peer.compactDisplayTitle)
                }
            }
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            let environment = self.environment
            let presentationData = environment.presentationData
            let text: String
            switch error {
            case .inviteRequestSent:
                environment.present(UndoOverlayController(presentationData: presentationData, content: .inviteRequestSent(title: presentationData.strings.Group_RequestToJoinSent, text: presentationData.strings.Group_RequestToJoinSentDescriptionGroup), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }))
                return
            case .tooMuchJoined:
                environment.push(oldChannelsController(context: context, intent: .join, completed: { [weak self] value in
                    if value {
                        self?.join(peer: peer)
                    }
                }))
                return
            case .tooMuchUsers:
                text = presentationData.strings.Conversation_UsersTooMuchError
            case .generic:
                text = presentationData.strings.Channel_ErrorAccessDenied
            }
            environment.present(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
        }))
    }

    /// Today's `.discussion` (`PeerInfoScreenPerformButtonAction.swift:42-53`): the linked group, known in the cached
    /// data, fetched, then its chat.
    private func openDiscussion() {
        let environment = self.environment
        let context = environment.context
        guard let cachedData = environment.data?.cachedData as? CachedChannelData, case let .known(maybeLinkedDiscussionPeerId) = cachedData.linkedDiscussionPeerId, let linkedDiscussionPeerId = maybeLinkedDiscussionPeerId else {
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: linkedDiscussionPeerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] peer in
            guard let peer, let navigationController = environment?.navigationController else {
                return
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
        })
    }

    /// Today's: the channel's monoforum fetched (nothing when it is not local), then its chat.
    private func openDirectMessages() {
        let environment = self.environment
        let context = environment.context
        guard let navigationController = environment.navigationController, case let .channel(channel) = environment.data?.peer, case let .broadcast(info) = channel.info, info.flags.contains(.hasMonoforum), let linkedMonoforumId = channel.linkedMonoforumId else {
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: linkedMonoforumId))
        |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] peer in
            guard let peer, let navigationController else {
                return
            }
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default))
        })
    }
}
