import Foundation
import CoreGraphics

/// A For you post row's swipe actions (Feed3 `feedSwipeActions`): Interesting sends `feed.likePost`, Not Interested
/// `feed.dislikePost`. Added's rows and search results do not swipe.
public enum NewsPostSwipeAction: Int32 {
    case interesting = 0
    case notInterested = 1
}

/// The left side's option, a swipe from the row's left edge: Interesting. The reveal control performs the left side's
/// first option on a full swipe.
public let newsPostLeftSwipeActions: [NewsPostSwipeAction] = [.interesting]

/// The right side's option, a swipe from the row's right edge: Not Interested. The reveal control draws the right
/// side's last option at the row's edge and performs it on a full swipe.
public let newsPostRightSwipeActions: [NewsPostSwipeAction] = [.notInterested]

/// The width of the strip along each of a post row's edges where a swipe reveals its actions: the chat list's folder
/// pager edge width (`ChatListControllerNode`, `.widthMultiplier(factor: 1/6, min: 22, max: 80)`).
public func newsRowRevealZoneWidth(width: CGFloat) -> CGFloat {
    return max(22.0, min(80.0, width / 6.0))
}

/// Whether a swipe that starts at `touchX` (in the row, `width` wide) is the row's own: the chat list's rule, on both
/// sides. From the right zone (`newsRowRevealZoneWidth`) a swipe reveals the right side's Not Interested, from the left
/// zone the left side's Interesting; from the middle a swipe is the tab bar's, to the next or the previous tab. An open
/// row closes from anywhere.
public func newsRowRevealAllowed(touchX: CGFloat, width: CGFloat) -> Bool {
    let zone = newsRowRevealZoneWidth(width: width)
    return touchX <= zone || touchX >= width - zone
}

/// The alpha each loaded post row gives its bottom separator. The separator between two rows is the upper row's,
/// and it fades with the lower row's swipe surface, as the chat list's do. `swipeAlphas` maps a loaded post row's
/// index to its own swipe separator alpha (1 closed, 0 open); a row without a post row directly below keeps 1.
public func newsSeparatorAlphasFromRowsBelow(_ swipeAlphas: [Int: CGFloat]) -> [Int: CGFloat] {
    var result: [Int: CGFloat] = [:]
    for index in swipeAlphas.keys {
        result[index] = swipeAlphas[index + 1] ?? 1.0
    }
    return result
}
