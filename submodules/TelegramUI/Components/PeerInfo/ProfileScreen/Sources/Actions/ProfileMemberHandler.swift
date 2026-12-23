import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import AvatarNode
import ContextUI
import PeerInfoUI
import PeerInfoData
import PeerInfoPanes
import PeerInfoCommon
import StoryContainerScreen
import ProfileModel
import PresentationDataUtils

/// A group's members (slice 5b, M §3): the short list's rows and the Members tab's, today's `openPeerInfo(isMember:)`,
/// `performMemberAction` (`PeerInfoScreen.swift:4497-4646`), `openMemberContextMenu` (`PeerInfoScreenOpenMember.swift`)
/// and `openAddMember` (`:4826-4835`), ported.
final class ProfileMemberHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private let menuPresenter: ProfileMenuPresenter
    private let selectAddMemberDisposable = MetaDisposable()
    private let addMemberDisposable = MetaDisposable()
    /// Members seen before, for an action that names its member by id once they are no longer in the current short
    /// list: the Members tab's (its list reaches beyond the short list), and earlier short lists (the list became the
    /// tab while a menu was open). The current short list always wins (`profileResolveMember`).
    private var recordedMembers: [Int64: PeerInfoMember] = [:]

    init(environment: ProfileActionEnvironment, menuPresenter: ProfileMenuPresenter) {
        self.environment = environment
        self.menuPresenter = menuPresenter
    }

    deinit {
        self.selectAddMemberDisposable.dispose()
        self.addMemberDisposable.dispose()
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case let .openMember(id):
            self.withMember(id) { member in
                self.openProfile(peer: member.peer)
            }
        case let .memberSendMessage(id):
            self.withMember(id) { member in
                guard let navigationController = self.environment.navigationController else {
                    return
                }
                self.environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.environment.context, chatLocation: .peer(member.peer)))
            }
        case let .memberEditRank(id):
            self.withMember(id) { member in
                self.editRank(member: member)
            }
        case let .memberPromote(id):
            self.withMember(id) { member in
                self.promote(member: member)
            }
        case let .memberRestrict(id):
            self.withMember(id) { member in
                self.restrict(member: member)
            }
        case let .memberRemove(id):
            self.removeMember(EnginePeer.Id(id))
        case .addMembers:
            self.openAddMembers()
        default:
            return false
        }
        return true
    }

    /// The Members tab's actions (today's `requestPerformPeerMemberAction`, `PeerInfoScreen.swift:1556-1576`).
    func perform(member: PeerInfoMember, action: PeerMembersListAction) {
        self.recordedMembers[member.id.toInt64()] = member
        switch action {
        case .open:
            self.openProfile(peer: member.peer)
        case .promote:
            self.promote(member: member)
        case .restrict:
            self.restrict(member: member)
        case .editRank:
            self.editRank(member: member)
        case .remove:
            self.removeMember(member.id)
        case let .openStories(sourceView):
            self.openStories(memberId: member.id, sourceView: sourceView)
        case let .openContextMenu(sourceNode, gesture):
            self.openMenu(member: member, sourceNode: sourceNode, gesture: gesture)
        }
    }

    /// The screen's data brought a short list: its members are recorded (see `recordedMembers`).
    func record(_ members: PeerInfoMembersData?) {
        if case let .shortList(_, list) = members {
            for member in list {
                self.recordedMembers[member.id.toInt64()] = member
            }
        }
    }

    private func withMember(_ id: Int64, _ f: (PeerInfoMember) -> Void) {
        var current: [Int64: PeerInfoMember] = [:]
        if case let .shortList(_, members) = self.environment.data?.members {
            current = Dictionary(members.map { ($0.id.toInt64(), $0) }, uniquingKeysWith: { first, _ in first })
        }
        if let member = profileResolveMember(id, current: current, recorded: self.recordedMembers) {
            f(member)
        }
    }

    /// Today's `openPeerInfo(peer:isMember:)` → `openMemberPeerInfo` (`PeerInfoScreen.swift:7190-7194`), on the main actor
    /// as today's controller method is.
    private func openProfile(peer: EnginePeer) {
        guard let controller = self.environment.controller else {
            return
        }
        let context = self.environment.context
        Task { @MainActor [weak controller] in
            guard let controller else {
                return
            }
            context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: .generic, source: controller, push: { [weak controller] infoController in
                (controller?.navigationController as? NavigationController)?.pushViewController(infoController)
            })
        }
    }

    /// The member menu from the Members tab's row (today's `openMemberContextMenu`): nothing to offer cancels the press.
    private func openMenu(member: PeerInfoMember, sourceNode: ASDisplayNode, gesture: ContextGesture?) {
        guard let enclosingPeer = self.environment.data?.peer else {
            gesture?.cancel()
            return
        }
        let entries = profileMemberMenu(profileMemberMenuInput(member: member, enclosingPeer: enclosingPeer, accountPeerId: self.environment.context.account.peerId))
        if entries.isEmpty {
            gesture?.cancel()
            return
        }
        let anchor: ProfileMenuAnchor
        if let node = sourceNode as? ContextExtractedContentContainingNode {
            anchor = .extractedNode(node)
        } else {
            anchor = .button(sourceNode.view)
        }
        self.menuPresenter.present(entries, anchor: anchor, gesture: gesture, dismissed: {})
    }

    // MARK: - Remove

    /// A refused removal says so: the row comes back (issue #266, where it came back with nothing said).
    private func removeMember(_ memberId: EnginePeer.Id) {
        let environment = self.environment
        let context = environment.context
        environment.data?.members?.membersContext.removeMember(memberId: memberId, failed: { [weak environment] in
            guard let environment else {
                return
            }
            let strings = environment.presentationData.strings
            environment.present(textAlertController(context: context, updatedPresentationData: environment.updatedPresentationData, title: nil, text: strings.Login_UnknownError, actions: [
                TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
            ]), in: .window(.root))
        })
    }

    // MARK: - Rank, Promote, Restrict

    private func editRank(member: PeerInfoMember) {
        guard let peer = self.environment.data?.peer else {
            return
        }
        let rank: String?
        let role: ChatRankInfoScreenRole
        switch member {
        case let .channelMember(participant, _):
            rank = participant.participant.rank
            switch participant.participant {
            case .creator:
                role = .creator
            case let .member(_, _, adminInfo, _, _, _):
                role = adminInfo != nil ? .admin : .member
            }
        case let .legacyGroupMember(_, roleValue, _, _, _, rankValue):
            rank = rankValue
            switch roleValue {
            case .creator:
                role = .creator
            case .admin:
                role = .admin
            case .member:
                role = .member
            }
        default:
            rank = nil
            role = .member
        }
        let context = self.environment.context
        self.environment.push(context.sharedContext.makeChatCustomRankSetupScreen(context: context, peerId: peer.id, participantId: member.id, rank: rank, role: role))
    }

    private func promote(member: PeerInfoMember) {
        guard let peer = self.environment.data?.peer, case let .channelMember(channelMember, _) = member else {
            return
        }
        var upgradedToSupergroupImpl: (() -> Void)?
        let controller = channelAdminController(context: self.environment.context, updatedPresentationData: self.environment.updatedPresentationData, peerId: peer.id, adminId: member.id, initialParticipant: channelMember.participant, updated: { _ in
        }, upgradedToSupergroup: { _, f in
            upgradedToSupergroupImpl?()
            f()
        }, transferedOwnership: { _ in })
        self.environment.push(controller)
        upgradedToSupergroupImpl = { [weak controller] in
            if let controller, let navigationController = controller.navigationController as? NavigationController {
                rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
            }
        }
    }

    private func restrict(member: PeerInfoMember) {
        guard let peer = self.environment.data?.peer, case let .channelMember(channelMember, _) = member else {
            return
        }
        var upgradedToSupergroupImpl: (() -> Void)?
        let controller = channelBannedMemberController(context: self.environment.context, updatedPresentationData: self.environment.updatedPresentationData, peerId: peer.id, memberId: member.id, initialParticipant: channelMember.participant, updated: { _ in
        }, upgradedToSupergroup: { _, f in
            upgradedToSupergroupImpl?()
            f()
        })
        self.environment.push(controller)
        upgradedToSupergroupImpl = { [weak controller] in
            if let controller, let navigationController = controller.navigationController as? NavigationController {
                rebuildControllerStackAfterSupergroupUpgrade(controller: controller, navigationController: navigationController)
            }
        }
    }

    // MARK: - Add Members

    /// Today's `openAddMember`: the frozen check, then the picker.
    private func openAddMembers() {
        let environment = self.environment
        guard let controller = environment.controller, !environment.presentAccountFrozenInfoIfNeeded(), let groupPeer = environment.data?.peer else {
            return
        }
        presentAddMembersImpl(context: environment.context, updatedPresentationData: environment.updatedPresentationData, parentController: controller, groupPeer: groupPeer, selectAddMemberDisposable: self.selectAddMemberDisposable, addMemberDisposable: self.addMemberDisposable)
    }

    // MARK: - Stories

    /// Today's `.openStories` (`PeerInfoScreen.swift:4566-4646`): from a member's avatar, the stories open from it;
    /// otherwise once the first slice loads, from the source view, which is hidden while they show.
    func openStories(memberId: EnginePeer.Id, sourceView: UIView) {
        guard let controller = self.environment.controller else {
            return
        }
        let context = self.environment.context
        if let avatarNode = sourceView.asyncdisplaykit_node as? AvatarNode {
            StoryContainerScreen.openPeerStories(context: context, peerId: memberId, parentController: controller, avatarNode: avatarNode)
            return
        }
        let storyContent = StoryContentContextImpl(context: context, isHidden: false, focusedPeerId: memberId, singlePeer: true)
        let _ = (storyContent.state
        |> filter { $0.slice != nil }
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak environment = self.environment, weak sourceView] _ in
            guard let environment else {
                return
            }
            var transitionIn: StoryContainerScreen.TransitionIn?
            if let sourceView {
                transitionIn = StoryContainerScreen.TransitionIn(
                    sourceView: sourceView,
                    sourceRect: sourceView.bounds,
                    sourceCornerRadius: sourceView.bounds.width * 0.5,
                    sourceIsAvatar: false
                )
                sourceView.isHidden = true
            }
            let storyContainerScreen = StoryContainerScreen(
                context: context,
                content: storyContent,
                transitionIn: transitionIn,
                transitionOut: { _, _ in
                    guard let sourceView else {
                        return nil
                    }
                    let destinationView = sourceView
                    return StoryContainerScreen.TransitionOut(
                        destinationView: destinationView,
                        transitionView: StoryContainerScreen.TransitionView(
                            makeView: { [weak destinationView] in
                                let parentView = UIView()
                                if let copyView = destinationView?.snapshotContentTree(unhide: true) {
                                    parentView.addSubview(copyView)
                                }
                                return parentView
                            },
                            updateView: { copyView, state, transition in
                                guard let view = copyView.subviews.first else {
                                    return
                                }
                                let size = state.sourceSize.interpolate(to: state.destinationSize, amount: state.progress)
                                transition.setPosition(view: view, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
                                transition.setScale(view: view, scale: size.width / state.destinationSize.width)
                            },
                            insertCloneTransitionView: nil
                        ),
                        destinationRect: destinationView.bounds,
                        destinationCornerRadius: destinationView.bounds.width * 0.5,
                        destinationIsAvatar: false,
                        completed: { [weak sourceView] in
                            sourceView?.isHidden = false
                        }
                    )
                }
            )
            environment.push(storyContainerScreen)
        })
    }
}

/// What a member's menu and row read (today's `availableActionsForMemberOfPeer`, `PeerInfoData.swift:2575`), as the
/// model's input.
func profileMemberMenuInput(member: PeerInfoMember, enclosingPeer: EnginePeer, accountPeerId: EnginePeer.Id) -> ProfileMemberMenuInput {
    let actions = availableActionsForMemberOfPeer(accountPeerId: accountPeerId, peer: enclosingPeer, member: member)
    let role: ProfileMemberRole
    switch member.role {
    case .creator:
        role = .creator
    case .admin:
        role = .admin
    case .member:
        role = .member
    }
    var isChannelGroup = false
    if case .channel = enclosingPeer {
        isChannelGroup = true
    }
    return ProfileMemberMenuInput(
        peerId: member.id.toInt64(),
        isSelf: member.id == accountPeerId,
        role: role,
        hasRank: !(member.rank ?? "").isEmpty,
        canEditRank: actions.contains(.editRank),
        canPromote: actions.contains(.promote),
        canRestrict: actions.contains(.restrict),
        isChannelGroup: isChannelGroup
    )
}
