import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import AlertComponent
import ChatListUI
import StatisticsUI
import PremiumUI
import PeerInfoStoryGridScreen
import NotificationExceptionsScreen
import ProfileModel

/// A group's own flows (slice 5b, M §2, §4a): Leave and Delete Group, Boost, Archived Stories, Statistics and Balance.
/// Each ports today's function in `PeerInfoScreen.swift`, cited where it is.
final class ProfileGroupHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .leaveGroup:
            self.openLeave(delete: false)
        case .deleteGroup:
            self.openLeave(delete: true)
        case .openBoost:
            self.openBoost()
        case .openArchivedStories:
            guard let peerId = self.environment.data?.peer?.id else {
                return true
            }
            self.environment.push(PeerInfoStoryGridScreen(context: self.environment.context, peerId: peerId, scope: .archive))
        case .openGroupStats:
            self.openStats(monetization: false)
        case .openPeerRevenue:
            self.openStats(monetization: true)
        case .deleteGroupFromEdit:
            self.openDeleteFromEdit()
        case .openTopicExceptions:
            // Today's (`PeerInfoScreenPerformButtonAction.swift:336-365`): the list updates on return.
            let environment = self.environment
            guard let peerId = environment.data?.peer?.id else {
                return true
            }
            environment.push(threadNotificationExceptionsScreen(context: environment.context, peerId: peerId, notificationExceptions: environment.forumTopicNotificationExceptions, updated: { [weak environment] value in
                environment?.forumTopicNotificationExceptions = value
                environment?.controller?.relayoutPage()
            }))
        default:
            return false
        }
        return true
    }

    // MARK: - Leave, Delete

    /// Today's `openLeavePeer(delete:)` (`PeerInfoScreen.swift:4741-4791`): the alert, then the chat list's removal
    /// (`deletePeerChat`), which asks the owner for a new one and pops back to the chat list's target.
    private func openLeave(delete: Bool) {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            let strings = self.environment.presentationData.strings
            var isGroup = false
            if case let .channel(channel) = peer, case .group = channel.info {
                isGroup = true
            } else if case .legacyGroup = peer {
                isGroup = true
            }
            let title: String
            let text: String
            let actionText: String
            if delete {
                title = isGroup ? strings.PeerInfo_DeleteGroupTitle : strings.PeerInfo_DeleteChannelTitle
                text = isGroup ? strings.PeerInfo_DeleteGroupText(peer.debugDisplayTitle).string : strings.PeerInfo_DeleteChannelText(peer.debugDisplayTitle).string
                actionText = strings.Common_Delete
            } else {
                title = isGroup ? strings.PeerInfo_LeaveGroupTitle : strings.PeerInfo_LeaveChannelTitle
                text = isGroup ? strings.PeerInfo_LeaveGroupText(peer.debugDisplayTitle).string : strings.PeerInfo_LeaveChannelText(peer.debugDisplayTitle).string
                actionText = strings.PeerInfo_AlertLeaveAction
            }
            self.environment.controller?.view.endEditing(true)
            self.environment.present(textAlertController(context: context, title: title, text: text, actions: [
                TextAlertAction(type: .destructiveAction, title: actionText, action: { [weak self] in
                    self?.removeChat(peer: peer, globally: delete)
                }),
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {})
            ], parseMarkdown: true), in: .window(.root))
        })
    }

    /// Edit mode's Delete Group: today's `openDeletePeer` (`PeerInfoScreen.swift:4696-4739`), a titled `AlertScreen`
    /// (master `ad784c6ff0`), then the chat list's removal for everyone.
    private func openDeleteFromEdit() {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.data?.peer?.id else {
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            let presentationData = self.environment.presentationData
            let strings = presentationData.strings
            var isGroup = false
            if case let .channel(channel) = peer, case .group = channel.info {
                isGroup = true
            } else if case .legacyGroup = peer {
                isGroup = true
            }
            let alertController = AlertScreen(
                title: isGroup ? strings.ChannelInfo_DeleteGroup : strings.ChannelInfo_DeleteChannel,
                text: isGroup ? strings.PeerInfo_DeleteGroupText(peer.debugDisplayTitle).string : strings.PeerInfo_DeleteChannelText(peer.debugDisplayTitle).string,
                actions: [
                    .init(title: strings.Common_Cancel),
                    .init(title: isGroup ? strings.PeerInfo_DeleteGroupTitle : strings.PeerInfo_DeleteChannelTitle, type: .defaultDestructive, action: { [weak self] in
                        self?.removeChat(peer: peer, globally: true)
                    })
                ],
                updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
            )
            self.environment.controller?.view.endEditing(true)
            self.environment.present(alertController, in: .window(.root))
        })
    }

    /// Today's `deletePeerChat` (`PeerInfoScreen.swift:4793-4811`).
    private func removeChat(peer: EnginePeer, globally: Bool) {
        guard let controller = self.environment.controller, let navigationController = controller.navigationController as? NavigationController else {
            return
        }
        guard let navigationTarget = resolveChatListNavigationTarget(navigationController: navigationController, excluding: controller) else {
            return
        }
        navigationTarget.chatListController.maybeAskForPeerChatRemoval(peer: EngineRenderedPeer(peer: peer), joined: false, deleteGloballyIfPossible: globally, completion: { [weak navigationController] deleted in
            guard deleted, let navigationController else {
                return
            }
            if let popToController = navigationTarget.popToController {
                let _ = navigationController.popToViewController(popToController, animated: true)
            } else {
                navigationController.popToRoot(animated: true)
            }
        }, removed: {
        })
    }

    // MARK: - Boost, Statistics, Balance

    /// Today's `openBoost` (`PeerInfoScreen.swift:3677-3708`): the owner and admins who invite see the boosts' statistics;
    /// others the boost levels screen, once both statuses load.
    private func openBoost() {
        let environment = self.environment
        let context = environment.context
        guard case let .channel(channel) = environment.data?.peer else {
            return
        }
        if channel.flags.contains(.isCreator) || (channel.adminRights?.rights.contains(.canInviteUsers) == true) {
            // Today's: the screen's boost status in, the boosts screen's fresh one back (a boost inside it unlocks a
            // broadcast's Auto-Translate; Appearance takes it; 6c review I1).
            environment.push(channelStatsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: channel.id, section: .boosts, boostStatus: environment.channelBoostStatus, boostStatusUpdated: { [weak environment] boostStatus in
                environment?.setChannelBoostStatus(boostStatus)
            }))
        } else {
            let _ = combineLatest(
                queue: Queue.mainQueue(),
                context.engine.peers.getChannelBoostStatus(peerId: channel.id),
                context.engine.peers.getMyBoostStatus()
            ).startStandalone(next: { [weak environment] boostStatus, myBoostStatus in
                guard let environment, let boostStatus, let myBoostStatus else {
                    return
                }
                environment.push(PremiumBoostLevelsScreen(
                    context: context,
                    peerId: channel.id,
                    mode: .user(mode: .current),
                    status: boostStatus,
                    myBoostStatus: myBoostStatus
                ))
            })
        }
    }

    /// Today's `openStats(section:)` for a group (`PeerInfoScreen.swift:3658-3675`): Statistics opens the group's; Balance
    /// the monetization section with the Stars revenue context the data holds.
    private func openStats(monetization: Bool) {
        let environment = self.environment
        let context = environment.context
        guard let data = environment.data, let peer = data.peer else {
            return
        }
        environment.controller?.view.endEditing(true)
        let statsController: ViewController
        if case let .channel(channel) = peer, case .group = channel.info {
            if monetization {
                statsController = channelStatsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: peer.id, section: .monetization, existingStarsRevenueContext: data.starsRevenueStatsContext, boostStatus: nil)
            } else {
                statsController = groupStatsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: peer.id)
            }
        } else {
            statsController = channelStatsController(context: context, updatedPresentationData: environment.updatedPresentationData, peerId: peer.id, section: monetization ? .monetization : .stats, boostStatus: nil)
        }
        environment.push(statsController)
    }
}
