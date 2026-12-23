import Foundation
import UIKit
import AccountContext
import Display
import SwiftSignalKit
import TelegramCore

/// A support account's list state, each value applied to the list's `ChatListNodeState` on the main queue as it arrives:
/// the Load more period, the other agents' claims and whether outgoing-only chats are hidden. Both chat list screens.
public func chatListSupportStateSubscription(supportContext: SupportContext, updateState: @escaping ((ChatListNodeState) -> ChatListNodeState) -> Void) -> Disposable {
    let disposables = DisposableSet()
    disposables.add((supportContext.chatListLoadTill
    |> deliverOnMainQueue).startStrict(next: { loadTill in
        updateState { state in
            var state = state
            state.supportChatListLoadTill = loadTill
            return state
        }
    }))
    disposables.add((supportContext.occupations
    |> deliverOnMainQueue).startStrict(next: { occupations in
        updateState { state in
            var state = state
            state.supportOccupations = occupations
            return state
        }
    }))
    disposables.add((supportContext.hidesChatsWithoutIncomingMessages
    |> deliverOnMainQueue).startStrict(next: { value in
        updateState { state in
            var state = state
            state.supportHidesChatsWithoutIncomingMessages = value
            return state
        }
    }))
    return disposables
}

extension ChatListNode {
    public func scrollToHighlightedChat() {
        guard case let .peer(peerId)? = self.interaction?.highlightedChatLocation?.location else {
            return
        }
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.ChatListIndex(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] index in
            guard let self, let index else {
                return
            }
            self.setChatListLocation(.scroll(index: index, sourceIndex: self.currentlyVisibleLatestChatListIndex() ?? .chatList(.absoluteLowerBound), scrollPosition: .center(.top), animated: true, filter: self.chatListFilter))
        })
    }

    func supportScrollDistanceKeepingRows(topInset: CGFloat) -> CGFloat {
        let insetDelta = self.insets.top - topInset
        guard case let .known(contentOffset) = self.visibleContentOffset() else {
            return insetDelta
        }
        if contentOffset <= 0.0 {
            return 0.0
        }
        return insetDelta > 0.0 ? min(contentOffset, insetDelta) : insetDelta
    }

    public func scrollToChatIfOutsideSafeZone(peerId: EnginePeer.Id) {
        var rowFrame: CGRect?
        self.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ChatListItemNode, case .peer(id: peerId) = itemNode.item?.content.chatLocation {
                rowFrame = itemNode.apparentFrame
            }
        }
        let position: ListViewScrollPosition
        if let rowFrame {
            let safeMargin: CGFloat = 16.0
            let safeTop = self.insets.top + safeMargin
            let safeBottom = self.visibleSize.height - self.insets.bottom - safeMargin
            if rowFrame.minY >= safeTop && rowFrame.maxY <= safeBottom {
                return
            }
            position = rowFrame.midY < (safeTop + safeBottom) * 0.5 ? .top(safeMargin) : .bottom(-safeMargin)
        } else {
            position = .visible
        }
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Messages.ChatListIndex(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] index in
            guard let self, let index else {
                return
            }
            self.setChatListLocation(.scroll(index: index, sourceIndex: self.currentlyVisibleLatestChatListIndex() ?? .chatList(.absoluteLowerBound), scrollPosition: position, animated: true, filter: self.chatListFilter))
        })
    }
}
