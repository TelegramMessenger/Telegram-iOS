import Foundation
import TelegramCore
import AccountContext

/// What deleting a peer row of a chat list removes.
public enum ChatListRowDeletion: Equatable {
    /// The peer's own chat.
    case peerChat
    /// A sub-chat of the account's Saved Messages, keyed by the peer it was saved from.
    case savedMessagesSubChat
    /// A channel's direct messages with one user, keyed by the user: the channel's sub-chat, which the server deletes
    /// with `messages.deleteSavedHistory(parent_peer:peer:)` (`removeForumChannelThread`).
    case monoforumSubChat(monoforumPeerId: EnginePeer.Id)
}

/// A row of a sub-chat list is keyed by the sub-chat's peer, a user, but is not that user's chat: deleting it as one
/// removed the account's private chat with the user and left the sub-chat to come back (issue #215).
public func chatListRowDeletion(location: ChatListControllerLocation, accountPeerId: EnginePeer.Id) -> ChatListRowDeletion {
    switch location {
    case .chatList, .forum:
        return .peerChat
    case let .savedMessagesChats(peerId):
        if peerId == accountPeerId {
            return .savedMessagesSubChat
        } else {
            return .monoforumSubChat(monoforumPeerId: peerId)
        }
    }
}

/// An action a row of a sub-chat list offers, on a swipe or in its long-press menu.
public enum ChatListSubChatAction: Equatable {
    case pin
    case unpin
    case markAsRead
    case markAsUnread
    case delete
}

/// The actions a row of a sub-chat list offers: a swipe to the left reveals `trailingSwipe`, one to the right
/// `leadingSwipe`, a long press opens `menu`.
public struct ChatListSubChatActions: Equatable {
    public var trailingSwipe: [ChatListSubChatAction]
    public var leadingSwipe: [ChatListSubChatAction]
    public var menu: [ChatListSubChatAction]
}

/// What a row of a sub-chat list offers, or nil outside one. Only what the server keeps for the sub-chat, as Telegram
/// Desktop's sublist menus: a saved sub-chat is pinned (`toggleSavedDialogPin`) and deleted; a channel's direct
/// messages with a user are marked read or unread (`markDialogUnread(parent_peer:)`) and deleted, and have no pin and
/// no notification settings of their own. The side list's "All Messages" row stands for the parent chat: none.
public func chatListSubChatActions(deletion: ChatListRowDeletion, isAllThreadsRow: Bool, isPinned: Bool, isUnread: Bool) -> ChatListSubChatActions? {
    let none = ChatListSubChatActions(trailingSwipe: [], leadingSwipe: [], menu: [])
    switch deletion {
    case .peerChat:
        return nil
    case .savedMessagesSubChat:
        if isAllThreadsRow {
            return none
        }
        let pin: ChatListSubChatAction = isPinned ? .unpin : .pin
        return ChatListSubChatActions(trailingSwipe: [pin, .delete], leadingSwipe: [], menu: [pin, .delete])
    case .monoforumSubChat:
        if isAllThreadsRow {
            return none
        }
        let read: ChatListSubChatAction = isUnread ? .markAsRead : .markAsUnread
        return ChatListSubChatActions(trailingSwipe: [.delete], leadingSwipe: [read], menu: [read, .delete])
    }
}
