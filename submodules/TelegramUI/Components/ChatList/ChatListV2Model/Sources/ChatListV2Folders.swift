import Foundation
import CoreGraphics

/// A root list's folder: All Chats or a chat folder (`ChatListFilterTabEntryId`).
public enum ChatListV2FolderId: Hashable {
    case all
    case filter(Int32)
}

/// The folders in the order the tabs and the pager show them (`ChatListControllerImpl.reloadFilters`): the server's
/// order, except that a non-premium account has All Chats first; All Chats is added first when the server's list lacks
/// it (`ChatListContainerNode.updateAvailableFilters`).
public func chatListV2FolderOrder(items: [ChatListV2FolderId], isPremium: Bool?) -> [ChatListV2FolderId] {
    var result: [ChatListV2FolderId] = []
    for item in items {
        if case .all = item, isPremium == false, !result.isEmpty {
            result.insert(item, at: 0)
        } else {
            result.append(item)
        }
    }
    if !result.contains(.all) {
        result.insert(.all, at: 0)
    }
    return result
}

/// The folder selected after the folders changed: the server's first folder at the first update; the selected one while
/// it exists; else the nearest folder before it that still exists, else All Chats. (`reloadFilters` searches from two
/// before the removed folder, skipping the one just before it, and traps when the removed folder was first; v2 takes the
/// nearest.)
public func chatListV2ResolvedFolderSelection(selected: ChatListV2FolderId?, previousOrder: [ChatListV2FolderId], order: [ChatListV2FolderId], first: ChatListV2FolderId) -> ChatListV2FolderId {
    guard let selected else {
        return first
    }
    if order.contains(selected) {
        return selected
    }
    if let index = previousOrder.firstIndex(of: selected) {
        for candidate in previousOrder[..<index].reversed() {
            if order.contains(candidate) {
                return candidate
            }
        }
    }
    return .all
}

/// The pages that exist: the selected folder and its neighbours (`ChatListContainerNode`, CLCN:1170-1183).
public func chatListV2PageIds(order: [ChatListV2FolderId], selected: ChatListV2FolderId) -> [ChatListV2FolderId] {
    guard let index = order.firstIndex(of: selected) else {
        return []
    }
    return Array(order[max(0, index - 1) ... min(order.count - 1, index + 1)])
}

/// Which way a swipe may go (`InteractiveTransitionGestureRecognizerDirections`): the folder pager's, or the one the pager
/// leaves to the tab bar's swipe between tabs.
public enum ChatListV2PagerDirections: Equatable {
    case none
    /// Both ways from the middle (`[.leftCenter, .rightCenter]`).
    case both
    /// Only with the finger moving left (`[.leftCenter]`): towards the next folder, or the next tab.
    case towardsNext
    /// Only with the finger moving right (`[.rightCenter]`): towards the previous folder, or the previous tab.
    case towardsPrevious
}

/// The pager's directions at touch-down (CLCN:559-589): none with one folder, off the root list, in edit mode, or while
/// the list is pulled past the strip. Where the list is a tab bar's tab (`leavesOutwardSwipesToTabs`) the swipe away from
/// the other folders at the first and the last one is the tab bar's, between tabs (`chatListV2TabSwipeDirections`);
/// anywhere else the pager keeps it and gives. The last folder is the last of the order: on the last one a free account
/// may switch to, with locked ones after it, the swipe on stays the pager's, which shows the folders limit. The swipe
/// that opened the story camera from the first folder went with the tabs' swipe, so one folder does not swipe.
public func chatListV2PagerDirections(folderCount: Int, isRoot: Bool, offset: ChatListV2ScrollOffset, storiesInset: CGFloat, firstFolderSelected: Bool, lastFolderSelected: Bool, isEditing: Bool, leavesOutwardSwipesToTabs: Bool) -> ChatListV2PagerDirections {
    if isEditing || !isRoot || folderCount <= 1 {
        return .none
    }
    if case let .known(value) = offset, value < -storiesInset {
        return .none
    }
    if leavesOutwardSwipesToTabs {
        if firstFolderSelected && lastFolderSelected {
            return .none
        } else if firstFolderSelected {
            return .towardsNext
        } else if lastFolderSelected {
            return .towardsPrevious
        }
    }
    return .both
}

/// What the pager leaves to the tab bar's swipe between tabs (`ViewController.tabBarSwipeAllowedDirections`), under the
/// pager's own conditions (the root list, not in edit mode, not pulled past the strip) and with the pager at rest: both
/// ways with one folder, to the previous tab at the first folder and to the next one at the last, nothing in between.
public func chatListV2TabSwipeDirections(folderCount: Int, isRoot: Bool, offset: ChatListV2ScrollOffset, storiesInset: CGFloat, firstFolderSelected: Bool, lastFolderSelected: Bool, isEditing: Bool, isPagerMoving: Bool) -> ChatListV2PagerDirections {
    if isEditing || !isRoot || isPagerMoving {
        return .none
    }
    if case let .known(value) = offset, value < -storiesInset {
        return .none
    }
    if folderCount <= 1 || (firstFolderSelected && lastFolderSelected) {
        return .both
    } else if firstFolderSelected {
        return .towardsPrevious
    } else if lastFolderSelected {
        return .towardsNext
    }
    return .none
}

/// The drag's resistance past the first or last folder (CLCN:673-678).
public func chatListV2PagerRubberBand(_ offset: CGFloat) -> CGFloat {
    let range: CGFloat = 600.0
    let coefficient: CGFloat = 0.4
    return (1.0 - (1.0 / ((offset * coefficient / range) + 1.0))) * range
}

/// The pager's fraction for a drag (positive: the finger moved right, towards the previous folder): past the first or
/// the last folder the pages give.
public func chatListV2PagerFraction(translation: CGFloat, width: CGFloat, selectedIndex: Int, maxIndex: Int) -> CGFloat {
    guard width > 0.0 else {
        return 0.0
    }
    if selectedIndex <= 0 && translation > 0.0 {
        return chatListV2PagerRubberBand(translation) / width
    }
    if selectedIndex >= maxIndex && translation < 0.0 {
        return -chatListV2PagerRubberBand(-translation) / width
    }
    return translation / width
}

/// The folder a release settles on (CLCN:746-801): a velocity above 10 pt/s decides in the direction of travel (and
/// against it keeps the folder); otherwise past half the width switches.
public func chatListV2PagerReleaseIndex(translation: CGFloat, velocity: CGFloat, width: CGFloat, selectedIndex: Int, maxIndex: Int) -> Int {
    var towardsNext: Bool?
    if abs(velocity) > 10.0 {
        if translation < 0.0 {
            towardsNext = velocity < 0.0 ? true : nil
        } else {
            towardsNext = velocity > 0.0 ? false : nil
        }
    } else if abs(translation) > width / 2.0 {
        towardsNext = translation < 0.0
    }
    guard let towardsNext else {
        return selectedIndex
    }
    if towardsNext {
        return min(selectedIndex + 1, maxIndex)
    } else {
        return max(selectedIndex - 1, 0)
    }
}

/// The offset a page that is not current goes to so that switching to it leaves the header as it is (CLCN:825-842,
/// `ChatListNavigationOffset`), or nil to leave it: with the header unfolded, the header's own offset (loading the
/// page's top when it is scrolled past it); with the header folded, the fold for a page inside it.
public func chatListV2MatchedOffset(current: ChatListV2ScrollOffset, other: ChatListV2ScrollOffset) -> CGFloat? {
    if case .none = other {
        return nil
    }
    let header = chatListV2HeaderInput(current)
    if header < ChatListV2HeaderMetrics.searchFold {
        if case let .known(value) = other, abs(value - header) < 0.5 {
            return nil
        }
        return header
    }
    if case let .known(value) = other, value < ChatListV2HeaderMetrics.searchFold {
        return ChatListV2HeaderMetrics.searchFold
    }
    return nil
}
