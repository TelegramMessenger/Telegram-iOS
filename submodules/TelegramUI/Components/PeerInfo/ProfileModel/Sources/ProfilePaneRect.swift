import CoreGraphics

/// Today's `ensurePaneRectVisible` test: a tab's rect, in the screen's coordinates, needs the tabs pinned when it lies
/// outside the screen vertically. Horizontally the tabs page, so a 1000 pt margin on each side keeps that out.
public func profilePaneRectNeedsPinning(rectInScreen: CGRect, viewBounds: CGRect) -> Bool {
    return !viewBounds.insetBy(dx: -1000.0, dy: 0.0).contains(rectInScreen)
}
