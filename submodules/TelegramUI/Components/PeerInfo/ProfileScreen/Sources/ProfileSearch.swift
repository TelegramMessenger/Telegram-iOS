import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import PeerInfoUI
import SearchUI
import ChatHistorySearchContainerNode
import PeerInfoPaneNode
import PeerInfoChatPaneNode
import PeerInfoChatListPaneNode
import ProfileModel

/// Search from the bar (report K §4.1–§4.2): today's `activateSearch` / `deactivateSearch`. A tab's messages of its kind,
/// the Saved tab's chat, Saved Messages' Chats tab's list, or the Members tab's members (`profileSearchKind`). The search owns the screen while it is open: the bar row hides, only the page's two search hosts take
/// touches, and the chat's expansion is refused.
final class ProfileSearch: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    private var searchDisplayController: SearchDisplayController?
    /// The page's navigation height at its last layout.
    private var navigationHeight: CGFloat = 0.0

    /// The page's hosts: the search bar goes into the bar host (`true`), the results into the content host.
    var insertSubnode: ((ASDisplayNode, Bool) -> Void)?
    /// The page lays out again (the hosts, the search's layout).
    var layoutUpdated: ((ContainedViewLayoutTransition) -> Void)?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    var isActive: Bool {
        return self.searchDisplayController != nil
    }

    /// The Members tab's search context, made when the group's members load (today's, `PeerInfoScreen.swift:2878-2883`):
    /// it starts loading its sections at once, which the search shows before anything is typed.
    private var groupMembersSearchContext: (peerId: EnginePeer.Id, context: GroupMembersSearchContext)?

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .activateSearch:
            self.activate()
        default:
            return false
        }
        return true
    }

    func activate() {
        guard !self.isActive, let controller = self.environment.controller, let layout = controller.validLayout, let interaction = self.environment.interaction else {
            return
        }
        controller.collapseExpandedPhoto()
        let paneKey = self.environment.paneContainer?.currentPaneKey
        let searchKind = profileSearchKind(paneKey)
        if searchKind == .savedChats {
            // Saved Messages' Chats tab (today's `PeerInfoChatListPaneNode.activateSearch`, PIS:5137-5139; slice 7a).
            (self.environment.paneContainer?.currentPane?.node as? PeerInfoChatListPaneNode)?.activateSearch()
            return
        }
        if searchKind == .savedChat {
            // The Saved Messages tab searches its own chat (K §4.3): the page hosts the chat's search bar as the tab's
            // navigation content.
            (self.environment.paneContainer?.currentPane?.node as? PeerInfoChatPaneNode)?.activateSearch()
            return
        }
        if searchKind == .members {
            if let peerId = self.environment.data?.peer?.id {
                self.activateMembersSearch(peerId: peerId, layout: layout)
            }
            return
        }
        guard case let .messages(tagMask) = searchKind else {
            return
        }
        // Search the chat the tabs list, not the profile's own chat.
        let chatLocation = controller.sharedMediaChatLocation.chatLocation
        guard let peerId = chatLocation.peerId else {
            return
        }
        controller.navigationBar?.setRowHiddenByScreen(true, transition: .animated(duration: 0.3, curve: .easeInOut))

        let presentationData = self.environment.presentationData
        let contentNode = ChatHistorySearchContainerNode(context: self.environment.context, peerId: peerId, threadId: chatLocation.threadId, tagMask: tagMask, interfaceInteraction: interaction)
        let searchDisplayController = SearchDisplayController(presentationData: presentationData, mode: .navigation, placeholder: presentationData.strings.Common_Search, hasBackground: false, contentNode: contentNode, cancel: { [weak self] in
            self?.deactivate()
        }, fieldStyle: .glass)
        self.searchDisplayController = searchDisplayController
        self.swapCloseWithSlotIfNeeded(searchDisplayController)
        // A message opens from the results first; a list row's menu offers no Select.
        self.environment.searchContentNode = contentNode
        self.environment.isSearching = true

        searchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: self.navigationHeight + 10.0, transition: .immediate)
        searchDisplayController.activate(insertSubnode: { [weak self] subnode, isSearchBar in
            self?.insertSubnode?(subnode, isSearchBar)
        }, placeholder: nil)
        self.layoutUpdated?(.immediate)
    }

    /// Makes the group's search context once its members load (`prepareMembersSearch`, today's timing).
    func prepareMembersSearch(peerId: EnginePeer.Id) {
        if let current = self.groupMembersSearchContext, current.peerId == peerId {
            return
        }
        self.groupMembersSearchContext = (peerId, GroupMembersSearchContext(context: self.environment.context, peerId: peerId))
    }

    /// The Members tab's search (today's `ChannelMembersSearchContainerNode`, `PeerInfoScreen.swift:5231-5240`): a result
    /// opens the member's profile. The search context is the group's, kept while the screen lives.
    private func activateMembersSearch(peerId: EnginePeer.Id, layout: ContainerViewLayout) {
        guard let controller = self.environment.controller else {
            return
        }
        let context = self.environment.context
        let searchContext: GroupMembersSearchContext
        if let current = self.groupMembersSearchContext, current.peerId == peerId {
            searchContext = current.context
        } else {
            searchContext = GroupMembersSearchContext(context: context, peerId: peerId)
            self.groupMembersSearchContext = (peerId, searchContext)
        }
        controller.navigationBar?.setRowHiddenByScreen(true, transition: .animated(duration: 0.3, curve: .easeInOut))
        let presentationData = self.environment.presentationData
        let contentNode = ChannelMembersSearchContainerNode(context: context, forceTheme: nil, peerId: peerId, mode: .searchMembers, filters: [], searchContext: searchContext, openPeer: { [weak self] peer, _ in
            guard let self, let controller = self.environment.controller, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            // Today's `openPeer(navigation: .info(nil))`: the member's profile, unless it is restricted here.
            guard peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil else {
                return
            }
            Task { @MainActor [weak controller] in
                context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: controller, push: { infoController in
                    navigationController.pushViewController(infoController)
                })
            }
        }, updateActivity: { _ in
        }, pushController: { [weak self] c in
            self?.environment.push(c)
        })
        let searchDisplayController = SearchDisplayController(presentationData: presentationData, mode: .navigation, placeholder: presentationData.strings.Common_Search, hasBackground: true, hasSeparator: true, contentNode: contentNode, cancel: { [weak self] in
            self?.deactivate()
        }, fieldStyle: .glass)
        self.searchDisplayController = searchDisplayController
        self.swapCloseWithSlotIfNeeded(searchDisplayController)
        self.environment.isSearching = true
        searchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: self.navigationHeight + 10.0, transition: .immediate)
        searchDisplayController.activate(insertSubnode: { [weak self] subnode, isSearchBar in
            self?.insertSubnode?(subnode, isSearchBar)
        }, placeholder: nil)
        self.layoutUpdated?(.immediate)
    }

    /// Today's glass searches (a tab's messages, the members): when the bar's slot is the row's rightmost key, the search's
    /// close comes in at its place and the slot's icon shrinks away first (master's `9cc0ae3df1`, PIS:5342-5346).
    private func swapCloseWithSlotIfNeeded(_ searchDisplayController: SearchDisplayController) {
        guard let barKeys = self.environment.controller?.barKeys, barKeys.slotIsRightmost else {
            return
        }
        searchDisplayController.closeReplacesScreenButton = true
        barKeys.setSlotIconHiddenBySearch(true)
    }

    func deactivate() {
        guard let searchDisplayController = self.searchDisplayController else {
            return
        }
        self.environment.controller?.barKeys.setSlotIconHiddenBySearch(false)
        self.searchDisplayController = nil
        self.environment.searchContentNode = nil
        self.environment.isSearching = false
        searchDisplayController.deactivate(placeholder: nil)
        self.environment.controller?.dismissAllTooltips()
        self.environment.controller?.navigationBar?.setRowHiddenByScreen(false, transition: .animated(duration: 0.4, curve: .spring))
        self.layoutUpdated?(.animated(duration: 0.4, curve: .spring))
    }

    /// Every page layout: today's `containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + 10)`.
    func containerLayoutUpdated(layout: ContainerViewLayout, navigationHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.navigationHeight = navigationHeight
        self.searchDisplayController?.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + 10.0, transition: transition)
    }
}
