import Foundation
import UIKit
import Display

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

public enum ChatListEscapeAction: Equatable {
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

/// What Escape does for a chat list screen, and the screen it closes: both chat list screens (`ChatListControllerImpl`,
/// chat list v2) resolve it here. Nil when the list is in no navigation stack: such a list only toggles its search.
public struct ChatListEscapeResolution {
    public let action: ChatListEscapeAction
    /// For `.closeScreen`: the screen on top, the covering one if there is one, else the one beside the list.
    public let target: ViewController?
    public let navigationController: NavigationController
}

/// Walks `list`'s navigation for `chatListEscapeAction`: the screens covering it or beside it (a split view's details
/// column), and whether a screen presented over everything keeps the key. `isSearchActive`: the list's search is open;
/// `hasInlineList`: a forum is open in place in the list, which Escape closes as its Back does.
public func chatListEscapeResolution(list: ViewController, isSearchActive: Bool, hasInlineList: Bool) -> ChatListEscapeResolution? {
    guard let navigationController = list.navigationController as? NavigationController else {
        return nil
    }
    // The root list is in the stack as the tab bar holding it.
    let tabBarController = list.parent as? TabBarController
    let listController: ViewController
    if let tabBarController {
        listController = tabBarController
    } else {
        listController = list
    }
    let controllers = navigationController.viewControllers.compactMap { $0 as? ViewController }
    guard let index = controllers.firstIndex(where: { $0 === listController }) else {
        return nil
    }

    let above = controllers[(index + 1)...]
    let coveringController: ViewController?
    let besideController: ViewController?
    if navigationController.isMasterDetailSplit && listController.navigationPresentation == .master {
        // A list in the master column: the details column (screens neither in the master column nor in a modal) stays
        // beside it.
        coveringController = above.last(where: { $0.navigationPresentation == .master || $0._presentedInModal })
        besideController = controllers.last(where: { $0.navigationPresentation != .master && !$0._presentedInModal })
    } else {
        // A phone's single stack, or a list pushed into a split view's details column (a forum opened from a link): what
        // is above it in its own column covers it.
        let isSplit = navigationController.isMasterDetailSplit
        coveringController = above.last(where: { !isSplit || $0.navigationPresentation != .master })
        besideController = nil
    }

    // A screen presented in the window over the navigation, or by one of these screens, that hides what is under it (the
    // media viewer, a story, a sheet). A toast or a tooltip does not.
    var isUnderPresentedScreen = false
    let isCovering: (ContainableController) -> Bool = { controller in
        return controller.blocksBackgroundWhenInOverlay || controller.isOpaqueWhenInOverlay
    }
    list.view.windowHost?.forEachController { controller in
        if !controllers.contains(where: { $0 === controller }) && isCovering(controller) {
            isUnderPresentedScreen = true
        }
    }
    for controller in [listController, list, coveringController, besideController] {
        controller?.forEachController { presented in
            if isCovering(presented) {
                isUnderPresentedScreen = true
            }
            return true
        }
    }

    let action = chatListEscapeAction(ChatListEscapeState(
        isUnderPresentedScreen: isUnderPresentedScreen,
        isSearchActive: isSearchActive,
        hasCoveringScreen: coveringController != nil,
        hasBesideScreen: besideController != nil,
        canLeave: hasInlineList || (tabBarController == nil && index > 0)
    ))
    return ChatListEscapeResolution(action: action, target: coveringController ?? besideController, navigationController: navigationController)
}

/// Closes `controller` for Escape through the screen's own Back action: a chat's sends a forum topic shown beside its
/// topic list back to all topics, and holds the navigation while a voice message is being recorded. Not `executeBack()`,
/// which without a back button runs the left item, in a chat's selection mode its Clear All.
public func chatListCloseFromEscape(_ controller: ViewController, navigationController: NavigationController) {
    if let navigationBar = controller.navigationBar {
        navigationBar.backPressed()
        return
    }
    let close: () -> Void = { [weak navigationController, weak controller] in
        if let navigationController, let controller {
            navigationController.filterController(controller, animated: true)
        }
    }
    if controller.attemptNavigation(close) {
        close()
    }
}
