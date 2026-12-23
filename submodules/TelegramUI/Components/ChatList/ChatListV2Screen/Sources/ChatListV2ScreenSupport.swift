import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListUI
import ContextUI
import SearchUI
import ComponentFlow

struct ChatListV2SupportNarrowList {
    let peerId: EnginePeer.Id
    let isRevealed: Bool

    var progress: CGFloat {
        return self.isRevealed ? 0.0 : 1.0
    }
}

// A support account's chat list (CLC:247-274, 3830-3842).
extension ChatListV2Screen {
    public func supportSelectSearchResult(downward: Bool) -> Bool {
        guard self.context.supportContext != nil else {
            return false
        }
        return (self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode)?.supportWalkResults(downward: downward) ?? false
    }

    public func supportRevealChat(peerId: EnginePeer.Id) {
        guard self.context.supportContext != nil, !self.isSearchActive else {
            return
        }
        self.componentView?.keyboardPage?.scrollToChatIfOutsideSafeZone(peerId: peerId)
    }

    // The list narrowed to its avatars beside an open chat (CLCN:2135-2152, 2280-2296).
    var supportNarrowList: ChatListV2SupportNarrowList? {
        guard self.context.supportContext != nil, let peerId = self.supportNarrowListPeerId else {
            return nil
        }
        return ChatListV2SupportNarrowList(peerId: peerId, isRevealed: self.supportNarrowListIsRevealed)
    }

    // The narrow list marks the open chat beside its avatar, not with the row's background.
    var supportRowHighlight: ChatListHighlightedLocation? {
        return self.supportNarrowList != nil ? nil : self.highlightedChatLocation
    }

    func supportNarrowListPeerIdUpdated(oldValue: EnginePeer.Id?) {
        guard self.context.supportContext != nil, self.supportNarrowListPeerId != oldValue else {
            return
        }
        self.supportUpdateSearchPresentation()
        if let peerId = self.supportNarrowListPeerId, let location = self.inlineChatListLocation, location != .forum(peerId: peerId) {
            DispatchQueue.main.async { [weak self] in
                self?.setInlineChatList(location: nil, animated: false)
            }
        }
        if oldValue != nil, self.supportNarrowListPeerId != nil {
            self.supportUpdateNarrowList()
        } else {
            self.applyHighlightedChatLocation(transition: .immediate)
        }
    }

    func supportNarrowListIsRevealedUpdated() {
        guard self.supportNarrowList != nil else {
            return
        }
        self.supportUpdateSearchPresentation()
        self.supportUpdateNarrowList()
    }

    private func supportUpdateNarrowList() {
        self.shared.onFoldersUpdated?(ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut)))
    }

    // The header's Abuse Bot button, in place of the story button (CLC:3012-3014).
    func openSupportAbuseBot() {
        chatListSupportOpenAbuseBot(context: self.context, theme: self.presentationData.theme, parentController: self)
    }

    // The search beside chats (CLCN:2068-2074).
    func supportUpdateSearchPresentation() {
        guard self.context.supportContext != nil, let contentNode = self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode else {
            return
        }
        chatListSupportApplySearchPresentation(contentNode, showsListOnly: self.supportShowsListOnly, narrowPeerId: self.supportNarrowListIsRevealed ? nil : self.supportNarrowListPeerId, followedChatLocation: self.supportFollowedChatLocation)
    }

    // CLC:370-381.
    func supportFollowedChatLocationUpdated(_ location: ChatLocation?) {
        guard self.context.supportContext != nil else {
            return
        }
        let previousLocation = self.supportFollowedChatLocation
        self.supportFollowedChatLocation = location
        self.supportUpdateSearchPresentation()
        if let peerId = chatListSupportFollowedPeerToReveal(showsListOnly: self.supportShowsListOnly, location: location, previousLocation: previousLocation) {
            self.componentView?.keyboardPage?.scrollToChatIfOutsideSafeZone(peerId: peerId)
            (self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode)?.supportScrollToChat(peerId: peerId)
        }
    }

    // The search field in the tab bar (CLC:4925-4928).
    func supportActivateTabBarSearch(_ searchDisplayController: SearchDisplayController, transition: ContainedViewLayoutTransition) {
        self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: true), transition: transition)
        chatListSupportAttachTabBarSearchBar(self, searchDisplayController: searchDisplayController, pendingText: self.supportPendingSearchText)
    }

    // Tab (CLC:5039-5053).
    func supportToggleTabBarSearch() {
        guard chatListSupportIsOnScreen(self, layout: self.currentContainerLayout) else {
            return
        }
        if !self.isSearchActive {
            self.tabBarActivateSearch()
        } else {
            self.tabBarDeactivateSearch()
        }
    }

    // The configurable shortcuts (CLC:5098-5112).
    func supportListKeyShortcuts() -> [KeyShortcut] {
        guard self.context.supportContext != nil else {
            return []
        }
        return chatListSupportKeyShortcuts(context: self.context, list: self, layout: { [weak self] in
            return self?.currentContainerLayout
        }, strings: self.presentationData.strings, actions: ChatListSupportKeyShortcutActions(present: { [weak self] controller in
            self?.present(controller, in: .window(.root))
        }, selectChat: { [weak self] downward in
            if let self, !self.supportSelectSearchResult(downward: downward) {
                self.componentView?.keyboardPage?.selectChat(downward ? .next(unread: false) : .previous(unread: false))
            }
        }, showCurrentChat: { [weak self] in
            self?.componentView?.keyboardPage?.scrollToHighlightedChat()
        }, openAbuseBot: { [weak self] in
            self?.openSupportAbuseBot()
        }, openChatHistory: { [weak self] steps in
            self?.supportOpenChatHistory(steps: steps)
        }))
    }

    // CLC:2983-2987.
    private func supportOpenChatHistory(steps: Int) {
        chatListSupportOpenChatHistory(context: self.context, list: self, layout: self.currentContainerLayout, steps: steps, open: { [weak self] peer in
            self?.openPeerFromSearch(peer: peer, threadId: nil, dismissSearch: false)
        })
    }

    // A chat preview walks to the chat above or below; Return opens it (CLC:3762-3771).
    func supportAddPreviewShortcuts(contextController: ContextController, peerId: EnginePeer.Id, peer: EnginePeer?) {
        guard !self.previewing else {
            return
        }
        chatListSupportInstallPreviewShortcuts(context: self.context, list: self, contextController: contextController, peer: peer, open: { [weak self] peer in
            self?.chatListDisplayNode.mainContainerNode.currentItemNode.peerSelected?(peer, nil, true, true, nil)
        }, move: { [weak self] contextController, downward in
            self?.supportMovePreview(contextController: contextController, peerId: peerId, downward: downward)
        })
    }

    // CLC:3787-3814.
    private func supportMovePreview(contextController: ContextController, peerId: EnginePeer.Id, downward: Bool) {
        if self.supportPreviewIsMoving {
            return
        }
        self.supportPreviewIsMoving = true
        let page = self.componentView?.page
        let _ = (chatListSupportPreviewNeighbour(context: self.context, peerId: peerId, chatListFilterId: self.chatListDisplayNode.mainContainerNode.currentItemNode.chatListFilter?.id, downward: downward)
        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak contextController, weak page] peer in
            guard let self else {
                return
            }
            self.supportPreviewIsMoving = false
            guard let contextController, let page, let peer, let rowNode = page.supportPreviewRow(peerId: peer.id) else {
                return
            }
            chatListSupportSwitchPreview(contextController, to: rowNode)
        })
    }

    // Typing on the list opens the search with the typed text (CLC:2965-2985).
    public func handleUnclaimedKeyPress(_ key: UIKey) -> Bool {
        guard self.context.supportContext != nil, let text = supportTypedText(key, appending: self.isSearchActive || self.supportPendingSearchText != nil) else {
            return false
        }
        guard chatListSupportTakesTypedText(self, layout: self.currentContainerLayout) else {
            return false
        }
        if self.isSearchActive {
            guard chatListSupportAppendTabBarSearchText(self, text: text) else {
                return false
            }
        } else if let pendingText = self.supportPendingSearchText {
            self.supportPendingSearchText = pendingText + text
        } else if self.v2SearchDisplayController == nil {
            self.supportPendingSearchText = text
            self.tabBarActivateSearch()
        } else {
            return false
        }
        return true
    }
}
