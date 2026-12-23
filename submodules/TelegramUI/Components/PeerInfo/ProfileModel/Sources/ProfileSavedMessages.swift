import Foundation

/// The title of the account's media-only profiles (slice 7a, O §2): Saved Messages, a Saved sub-chat's.
public enum ProfileSavedMessagesTitle: Equatable {
    /// `Conversation_SavedMessages`.
    case savedMessages
    /// `Conversation_MyNotes`: the account's own thread in Saved Messages.
    case myNotes
    /// `ChatList_AuthorHidden`: the anonymous saved peer.
    case authorHidden
    /// The saved peer's own title.
    case savedPeer
}

/// Today's rule (`PeerInfoHeaderNode.swift:1282-1313`), with the header's peer (the saved peer in a sub-chat, else the
/// account): the account is Saved Messages, or My Notes in a thread; the anonymous saved peer is Author Hidden.
public func profileSavedMessagesTitle(isAccount: Bool, isThread: Bool, isAnonymous: Bool) -> ProfileSavedMessagesTitle {
    if isAccount {
        return isThread ? .myNotes : .savedMessages
    }
    if isAnonymous {
        return .authorHidden
    }
    return .savedPeer
}
