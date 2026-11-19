import CoreGraphics

/// The page's scroll offset after a relayout that moved the tabs: a size change (a rotation, a fold, a split-view
/// resize) or a card above them that arrived or grew. A page pinned at its tabs before (within half a point of its
/// pinned offset) stays pinned at the new pinned offset; any other offset stays, clamped to the new content. A nil
/// pinned offset means the page has no tabs.
public func profileContentOffsetAfterRelayout(offset: CGFloat, previousPinnedOffset: CGFloat?, pinnedOffset: CGFloat?, maxOffset: CGFloat) -> CGFloat {
    if let previousPinnedOffset, let pinnedOffset, offset >= previousPinnedOffset - 0.5 {
        return pinnedOffset
    }
    return max(0.0, min(offset, maxOffset))
}

/// Where the bar's button row is centred before the bar has laid out. The glass bar puts its 44 pt row in a 60 pt
/// nominal row 2 pt under the status bar, whatever its own height (60, or 68 for a modal; `NavigationBarNode`).
public func profileRowCenterFallback(navigationHeight: CGFloat, barHeight: CGFloat) -> CGFloat {
    return navigationHeight - barHeight + 2.0 + 30.0
}

/// The bar's height as `ViewController.navigationLayout` chooses it: 68 pt in a modal for a glass controller, which the
/// profile always is (a phone's modal card and the iPad's form sheet alike), else 60 pt.
public func profileBarHeight(presentedInGlassModal: Bool) -> CGFloat {
    return presentedInGlassModal ? 68.0 : 60.0
}
