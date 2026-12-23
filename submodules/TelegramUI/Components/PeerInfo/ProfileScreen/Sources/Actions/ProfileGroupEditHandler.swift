import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import UndoUI
import PeerInfoUI
import InviteLinksUI
import PeerNameColorScreen
import PeerInfoCommon
import ProfileModel

/// A group's edit rows (slice 5c, M §6.1–§6.2): each opens today's screen, as today's `editingOpen…` functions do
/// (`PeerInfoScreen.swift`, cited per row). A legacy group's Group Type and Chat History can upgrade it to a supergroup;
/// the stack is rebuilt as today's.
final class ProfileGroupEditHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// Today's boost status, fetched when the screen opens for a channel (`PeerInfoScreen.swift:2633-2657`), kept in the
    /// environment: Appearance takes it, Auto-Translate's lock reads it.
    private let boostStatusDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable()

    init(environment: ProfileActionEnvironment, peerId: EnginePeer.Id) {
        self.environment = environment
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            // Today's gate (`PeerInfoScreen.swift:2641-2647`): a broadcast's owner or admins, and any group (6a review M5).
            let context = environment.context
            self.boostStatusDisposable.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<ChannelBoostStatus?, NoError> in
                guard case let .channel(channel) = peer else {
                    return .single(nil)
                }
                switch channel.info {
                case .broadcast:
                    if channel.flags.contains(.isCreator) || channel.adminRights != nil {
                        return context.engine.peers.getChannelBoostStatus(peerId: peerId)
                    }
                    return .single(nil)
                case .group:
                    return context.engine.peers.getChannelBoostStatus(peerId: peerId)
                }
            }
            |> deliverOnMainQueue).startStrict(next: { [weak environment] status in
                environment?.setChannelBoostStatus(status)
            }))
        }
    }

    deinit {
        self.boostStatusDisposable.dispose()
        self.actionDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.data?.peer else {
            switch action {
            case .openGroupType, .openGroupChatHistory, .openGroupInviteLinks, .openGroupLinkedChannel, .openGroupReactions, .openGroupWelcomeMessages, .openGroupAppearance, .openForumSettings, .showTopicsLimited, .openGroupMembersList, .openGroupPermissions, .openGroupAdmins, .openGroupMemberRequests, .openGroupRemovedUsers, .openGroupRecentActions, .openGroupCommunity, .removeGroupFromCommunity, .addGroupToCommunity:
                return true
            default:
                return false
            }
        }
        let updatedPresentationData = environment.updatedPresentationData
        switch action {
        case .openGroupType:
            // `editingOpenPublicLinkSetup` (`:3916-3934`).
            self.pushUpgrading { upgraded in
                return channelVisibilityController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, mode: .generic, upgradedToSupergroup: { _, f in
                    upgraded()
                    f()
                })
            }
        case .openGroupChatHistory:
            // `editingOpenPreHistorySetup` (`:4432-4448`).
            self.pushUpgrading { upgraded in
                return groupPreHistorySetupController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, upgradedToSupergroup: { _, f in
                    upgraded()
                    f()
                })
            }
        case .openGroupInviteLinks:
            // `editingOpenInviteLinksSetup` (`:4181-4183`).
            environment.push(inviteLinkListController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, admin: nil))
        case .openGroupLinkedChannel:
            // `editingOpenDiscussionGroupSetup` (`:4185-4190`).
            environment.push(channelDiscussionGroupSetupController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupReactions:
            // `editingOpenReactionsSetup`'s group branch (`:4289-4305`).
            environment.push(peerAllowedReactionListController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupWelcomeMessages:
            // `editingOpenWelcomeMessages` (`:4307-4319`): the welcome messages' chat, modal.
            let contents = WelcomeMessageSetupChatContents(context: context, peerId: peer.id)
            let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .customChatContents, subject: .customChatContents(contents: contents), botStart: nil, mode: .standard(.default), params: nil)
            chatController.navigationPresentation = .modal
            environment.push(chatController)
        case .openGroupAppearance:
            // `editingOpenNameColorSetup` (`:4125-4134`): the frozen check, then a channel's appearance.
            guard !environment.presentAccountFrozenInfoIfNeeded(), case .channel = peer else {
                return true
            }
            environment.push(ChannelAppearanceScreen(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, boostStatus: environment.channelBoostStatus))
        case .openForumSettings:
            // `openForumSettings` (`:4349-4355`).
            environment.push(context.sharedContext.makeForumSettingsScreen(context: context, peerId: peer.id))
        case let .showTopicsLimited(limit):
            // `displayTopicsLimited` (`:713-727`).
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let text: String
            switch limit {
            case let .participants(minCount):
                text = environment.presentationData.strings.PeerInfo_TopicsLimitedParticipantCountText(Int32(minCount))
            case .discussion:
                text = environment.presentationData.strings.PeerInfo_TopicsLimitedDiscussionGroups
            }
            environment.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_topics", scale: 0.066, colors: [:], title: nil, text: text, customUndoText: nil, timeout: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        case .openGroupMembersList:
            // `openParticipantsSection(.members)` (`:4412-4428`).
            environment.push(channelMembersController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupAdmins:
            environment.push(channelAdminsController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupRemovedUsers:
            environment.push(channelBlacklistController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupMemberRequests:
            environment.push(inviteRequestsController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, existingContext: environment.data?.requestsContext))
        case .openGroupPermissions:
            // `openPermissions` (`:4459-4464`).
            environment.push(channelPermissionsController(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id))
        case .openGroupRecentActions:
            // `openRecentActions` (`PeerInfoScreenOpenChat.swift:265-271`).
            environment.push(context.sharedContext.makeChatRecentActionsController(context: context, peer: peer, adminPeerId: nil, starsState: environment.data?.starsRevenueStatsState))
        case .openGroupCommunity:
            // The community card (`PeerInfoProfileItems.swift:1684-1696`): its view as a sheet.
            guard let linked = environment.data?.linkedCommunityData else {
                return true
            }
            environment.push(context.sharedContext.makeCommunityViewScreen(context: context, communityId: linked.peer.id, mode: .sheet))
        case .removeGroupFromCommunity:
            self.removeFromCommunity(peer: peer)
        case .addGroupToCommunity:
            // `editingOpenAddToCommunity` (`:4192-4197`).
            environment.push(context.sharedContext.makeCommunitiesScreen(context: context, peerId: peer.id))
        default:
            return false
        }
        return true
    }

    /// Pushes a screen that may upgrade a legacy group, rebuilding the stack after an upgrade as today's.
    private func pushUpgrading(_ make: (@escaping () -> Void) -> ViewController) {
        var upgradedToSupergroupImpl: (() -> Void)?
        let controller = make({
            upgradedToSupergroupImpl?()
        })
        self.environment.push(controller)
        upgradedToSupergroupImpl = { [weak controller] in
            if let controller, let navigationController = controller.navigationController as? NavigationController {
                rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
            }
        }
    }

    /// `editingRemoveFromCommunity` (`:4199-4254`): today's alert, then the engine's unlink, which also writes the
    /// group's and the community's local link (today's postbox transaction); an error shows the generic alert.
    private func removeFromCommunity(peer: EnginePeer) {
        let environment = self.environment
        let context = environment.context
        guard case let .channel(channel) = peer, let communityId = channel.linkedCommunityId else {
            return
        }
        let strings = environment.presentationData.strings
        let remove: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            self.actionDisposable.set((context.engine.peers.unlinkCommunityPeer(communityId: communityId, peerId: peer.id)
            |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
                guard let environment = self?.environment else {
                    return
                }
                environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: environment.presentationData.strings.Login_UnknownError, actions: [
                    TextAlertAction(type: .defaultAction, title: environment.presentationData.strings.Common_OK, action: {})
                ]), in: .window(.root))
            }))
        }
        environment.present(textAlertController(
            context: context,
            title: strings.Community_RemoveChat_Title,
            text: strings.Community_RemoveChat_Text,
            actions: [
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultDestructiveAction, title: strings.Community_RemoveChat_Remove, action: {
                    remove()
                })
            ]
        ), in: .window(.root))
    }
}
