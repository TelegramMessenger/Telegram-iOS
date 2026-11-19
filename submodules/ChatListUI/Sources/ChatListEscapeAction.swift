import Foundation

/// What a chat list knows when Escape is pressed on a hardware keyboard and no screen in front of it took the key.
/// Shortcuts are collected from every controller and the one enumerated last wins, so a screen above the list that
/// registers its own Escape (a menu, an alert, the media viewer, a profile and the like) handles it instead.
struct ChatListEscapeState: Equatable {
    /// A screen is presented over the navigation, covering the list and what is pushed over it (a sheet, a viewer whose
    /// text field has the keyboard). It is the top screen: it took Escape or ignores it, and nothing under it closes.
    var isUnderPresentedScreen: Bool
    /// The list's search is open.
    var isSearchActive: Bool
    /// A screen is drawn over the list: pushed above it on a phone, or above it in a split view's master column.
    var hasCoveringScreen: Bool
    /// A screen is in a split view's details column, beside the list.
    var hasBesideScreen: Bool
    /// The list was pushed (the Archive, a forum's topics, Saved Messages' chats) or shows a forum opened in place, so
    /// Escape can go back from it; the root chat list in the tab bar cannot be left.
    var canLeave: Bool
}

enum ChatListEscapeAction: Equatable {
    /// Close the screen on top through its Back: the covering one if there is one, else the one beside the list.
    case closeScreen
    case deactivateSearch
    /// Go back from the list to the screen under it.
    case leave
    case activateSearch
    case none
}

/// Escape closes the screen on top. A screen presented over the navigation keeps the key; else a screen over the list
/// closes, then a visible search, then the screen beside the list; then a pushed list is left; only on the root chat
/// list with nothing open does Escape open the search.
func chatListEscapeAction(_ state: ChatListEscapeState) -> ChatListEscapeAction {
    if state.isUnderPresentedScreen {
        return .none
    }
    if state.hasCoveringScreen {
        return .closeScreen
    }
    if state.isSearchActive {
        return .deactivateSearch
    }
    if state.hasBesideScreen {
        return .closeScreen
    }
    return state.canLeave ? .leave : .activateSearch
}
