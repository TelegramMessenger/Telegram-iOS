import Foundation

/// A screen open over or beside a chat list, as Escape sees it: a chat (a `ChatController`), which Escape closes
/// through its Back, or another screen, which keeps Escape (it has its own, or Escape does nothing there).
enum ChatListEscapeScreen: Equatable {
    case chat
    case other
}

/// What a chat list knows when Escape is pressed on a hardware keyboard and no screen in front of it took the key (a
/// menu, an alert, the media viewer, a profile and the like register their own Escape, which wins).
struct ChatListEscapeState: Equatable {
    /// The list's search is open.
    var isSearchActive: Bool
    /// The screen drawn over the list: pushed above it on a phone, or above it in a split view's master column.
    var coveringScreen: ChatListEscapeScreen?
    /// The screen in a split view's details column, beside the list.
    var besideScreen: ChatListEscapeScreen?
    /// The list was pushed (the Archive, a forum's topics, Saved Messages' chats) or shows a forum opened in place, so
    /// Escape can go back from it; the root chat list in the tab bar cannot be left.
    var canLeave: Bool
}

enum ChatListEscapeAction: Equatable {
    /// Close the chat: the covering one if there is one, else the one beside the list.
    case closeChat
    case deactivateSearch
    /// Go back from the list to the screen under it.
    case leave
    case activateSearch
    case none
}

/// Escape's order (issue #257): a search field that is visible closes first; then an open chat; then a pushed list is
/// left; only on the root chat list with nothing open does Escape open the search. A list hidden under another screen
/// never acts on itself.
func chatListEscapeAction(_ state: ChatListEscapeState) -> ChatListEscapeAction {
    switch state.coveringScreen {
    case .chat:
        return .closeChat
    case .other:
        return .none
    case nil:
        break
    }
    if state.isSearchActive {
        return .deactivateSearch
    }
    switch state.besideScreen {
    case .chat:
        return .closeChat
    case .other:
        return .none
    case nil:
        break
    }
    return state.canLeave ? .leave : .activateSearch
}
