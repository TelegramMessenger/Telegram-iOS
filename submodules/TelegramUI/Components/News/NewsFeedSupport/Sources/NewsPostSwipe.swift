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

/// The width of the strip along a post row's right edge where a swipe reveals its actions instead of paging: the chat
/// list's folder pager edge width (`ChatListControllerNode`, `.widthMultiplier(factor: 1/6, min: 22, max: 80)`).
public func newsPagerRevealZoneWidth(width: CGFloat) -> CGFloat {
    return max(22.0, min(80.0, width / 6.0))
}

/// Whether For You's pager leaves a touch to the row it starts on: a post row with swipe actions, inside the reveal
/// zone. Everywhere else a leftward swipe pages to Added (the chat list's rule with folders). Rows end at the list's
/// right safe inset (unlike the chat list's, which run under it), so the zone ends at that edge and is sized from the
/// width up to it; with no inset it is the list's edge, as in the chat list. `touchX` is in the list's coordinates.
/// For you's pager never pages right, so a swipe from a row's left edge is always the row's; Added's rows do not swipe,
/// so its pager pages back from anywhere but the screen's left-edge strip, where it fails as For you's does.
public func newsPagerDefersToRowReveal(touchX: CGFloat, width: CGFloat, rightInset: CGFloat, isOnRevealableRow: Bool) -> Bool {
    let rowRightEdge = width - rightInset
    return isOnRevealableRow && touchX >= rowRightEdge - newsPagerRevealZoneWidth(width: rowRightEdge)
}

/// Whether a swipe that starts at `touchX` (in the row, `width` wide) is the row's own: the chat list's rule, on both
/// sides. From the right zone (`newsPagerRevealZoneWidth`) a swipe reveals the right side's Not Interested, from the
/// left zone the left side's Interesting; from the middle a swipe is the pager's, or nothing. An open row closes from
/// anywhere.
public func newsRowRevealAllowed(touchX: CGFloat, width: CGFloat) -> Bool {
    let zone = newsPagerRevealZoneWidth(width: width)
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
