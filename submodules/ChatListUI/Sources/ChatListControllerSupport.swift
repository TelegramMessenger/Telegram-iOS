import Foundation
import UIKit
import AccountContext
import ContextUI
import Display
import OverlayStatusController
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

extension ChatListControllerImpl {
    func supportShowsListOnlyUpdated(oldValue: Bool) {
        if self.supportShowsListOnly != oldValue, self.isNodeLoaded {
            self.chatListDisplayNode.effectiveContainerNode.supportKeepRowsOnNextInsetChange()
            self.chatListDisplayNode.supportUpdateSearchContent()
        }
    }

    func supportNarrowListPeerIdUpdated(oldValue: EnginePeer.Id?) {
        guard self.supportNarrowListPeerId != oldValue, self.isNodeLoaded else {
            return
        }
        if let peerId = self.supportNarrowListPeerId, let location = self.chatListDisplayNode.inlineStackContainerNode?.location, location != .forum(peerId: peerId) {
            DispatchQueue.main.async { [weak self] in
                self?.setInlineChatList(location: nil, animated: false)
            }
        }
        if oldValue != nil, self.supportNarrowListPeerId != nil {
            self.chatListDisplayNode.supportNarrowListPeerUpdated()
        } else {
            self.chatListDisplayNode.effectiveContainerNode.updateSelectedChatLocation(data: self.supportNarrowListPeerId != nil ? nil : self.supportFollowedChatLocation, progress: 1.0, transition: .immediate)
        }
    }

    func supportUpdateFollowedChat(_ location: ChatLocation?, progress: CGFloat, transition: ContainedViewLayoutTransition) {
        self.chatListDisplayNode.effectiveContainerNode.updateSelectedChatLocation(data: self.supportNarrowListPeerId != nil ? nil : location, progress: progress, transition: transition)
        let previousLocation = self.supportFollowedChatLocation
        self.supportFollowedChatLocation = location
        self.chatListDisplayNode.supportUpdateSearchContent()
        if let peerId = chatListSupportFollowedPeerToReveal(showsListOnly: self.supportShowsListOnly, location: location, previousLocation: previousLocation) {
            self.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToChatIfOutsideSafeZone(peerId: peerId)
            self.chatListDisplayNode.supportScrollSearchToChat(peerId: peerId)
        }
    }

    private var supportListIsOnScreen: Bool {
        return chatListSupportIsOnScreen(self, layout: self.validLayout)
    }

    func supportToggleSearch() -> Bool {
        guard self.context.supportContext != nil, self.parent is TabBarController else {
            return false
        }
        if self.supportListIsOnScreen {
            if self.displayNavigationBar {
                self.tabBarActivateSearch()
            } else {
                self.tabBarDeactivateSearch()
            }
        }
        return true
    }

    public func handleUnclaimedKeyPress(_ key: UIKey) -> Bool {
        guard self.context.supportContext != nil, let text = supportTypedText(key, appending: self.isSearchActive || self.supportPendingSearchText != nil) else {
            return false
        }
        guard chatListSupportTakesTypedText(self, layout: self.validLayout) else {
            return false
        }
        if self.isSearchActive {
            guard chatListSupportAppendTabBarSearchText(self, text: text) else {
                return false
            }
        } else if let pendingText = self.supportPendingSearchText {
            self.supportPendingSearchText = pendingText + text
        } else if self.chatListDisplayNode.searchDisplayController == nil {
            self.supportPendingSearchText = text
            self.tabBarActivateSearch()
        } else {
            return false
        }
        return true
    }

    private func supportOpenChatHistory(steps: Int) {
        chatListSupportOpenChatHistory(context: self.context, list: self, layout: self.validLayout, steps: steps, open: { [weak self] peer in
            self?.chatListDisplayNode.requestOpenPeerFromSearch?(peer, nil, false)
        })
    }

    func openSupportAbuseBot() {
        chatListSupportOpenAbuseBot(context: self.context, theme: self.presentationData.theme, parentController: self)
    }

    func supportListKeyShortcuts(strings: PresentationStrings) -> [KeyShortcut] {
        return chatListSupportKeyShortcuts(context: self.context, list: self, layout: { [weak self] in
            return self?.validLayout
        }, strings: strings, actions: ChatListSupportKeyShortcutActions(present: { [weak self] controller in
            self?.present(controller, in: .window(.root))
        }, selectChat: { [weak self] downward in
            if let self, !self.supportSelectSearchResult(downward: downward) {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.selectChat(downward ? .next(unread: false) : .previous(unread: false))
            }
        }, showCurrentChat: { [weak self] in
            self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToHighlightedChat()
        }, openAbuseBot: { [weak self] in
            self?.openSupportAbuseBot()
        }, openChatHistory: { [weak self] steps in
            self?.supportOpenChatHistory(steps: steps)
        }))
    }

    func supportAddPreviewShortcuts(contextController: ContextController, peerId: EnginePeer.Id, peer: EnginePeer?) {
        guard !self.previewing else {
            return
        }
        chatListSupportInstallPreviewShortcuts(context: self.context, list: self, contextController: contextController, peer: peer, open: { [weak self] peer in
            self?.chatListDisplayNode.mainContainerNode.peerSelected?(peer, nil, true, true, nil)
        }, move: { [weak self] contextController, downward in
            self?.supportMovePreview(contextController: contextController, peerId: peerId, downward: downward)
        })
    }

    public func supportSelectSearchResult(downward: Bool) -> Bool {
        guard self.context.supportContext != nil else {
            return false
        }
        return self.chatListDisplayNode.supportWalkSearchResults(downward: downward)
    }

    public func supportRevealChat(peerId: EnginePeer.Id) {
        guard self.context.supportContext != nil, self.isNodeLoaded, !self.isSearchActive else {
            return
        }
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.scrollToChatIfOutsideSafeZone(peerId: peerId)
    }

    private func supportMovePreview(contextController: ContextController, peerId: EnginePeer.Id, downward: Bool) {
        if self.supportPreviewIsMoving {
            return
        }
        self.supportPreviewIsMoving = true
        let listNode = self.chatListDisplayNode.mainContainerNode.currentItemNode
        let _ = (chatListSupportPreviewNeighbour(context: self.context, peerId: peerId, chatListFilterId: listNode.chatListFilter?.id, downward: downward)
        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak contextController, weak listNode] peer in
            guard let self else {
                return
            }
            self.supportPreviewIsMoving = false
            guard let contextController, let listNode, let peer else {
                return
            }
            listNode.scrollToChatIfOutsideSafeZone(peerId: peer.id)
            var rowNode: ChatListItemNode?
            listNode.forEachItemNode { itemNode in
                if let itemNode = itemNode as? ChatListItemNode, case .peer(id: peer.id) = itemNode.item?.content.chatLocation {
                    rowNode = itemNode
                }
            }
            guard let rowNode else {
                return
            }
            chatListSupportSwitchPreview(contextController, to: rowNode)
        })
    }
}

public func chatListSupportOpenAbuseBot(context: AccountContext, theme: PresentationTheme, parentController: ViewController) {
    let controller = OverlayStatusController(theme: theme, type: .loading(cancelled: nil))
    parentController.present(controller, in: .window(.root))

    let navigationController = parentController.navigationController as? NavigationController
    let _ = (context.engine.peers.resolvePeerByName(name: "AbuseBot", referrer: nil)
    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
        guard case let .result(peer) = result else {
            return .complete()
        }
        return .single(peer)
    }
    |> deliverOnMainQueue).startStandalone(next: { [weak controller] peer in
        controller?.dismiss()
        if let peer, let navigationController {
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
        }
    })
}
