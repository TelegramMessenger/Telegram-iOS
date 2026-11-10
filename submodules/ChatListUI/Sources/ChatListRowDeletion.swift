import Foundation
import TelegramCore
import AccountContext

/// What deleting a peer row of a chat list removes.
enum ChatListRowDeletion: Equatable {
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
func chatListRowDeletion(location: ChatListControllerLocation, accountPeerId: EnginePeer.Id) -> ChatListRowDeletion {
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
