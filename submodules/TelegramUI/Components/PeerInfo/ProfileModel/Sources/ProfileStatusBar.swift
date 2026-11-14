import CoreGraphics

/// Whether the status bar draws light: over the coloured look's gradient, while no status block reaches the panes,
/// which run in the page colour from `panesMinY` (on screen; nil without tabs) to the bottom, across the whole width.
/// A status bar across the top (`statusBlocks` empty) is always over the gradient, which fills the bar too. iPhone Duo
/// keeps its status in corner blocks (`ContainerViewLayout.reservedCorners`, as rects on screen); folded portrait's
/// 84 × 170 reaches below the bar, so a pinned page has its panes under the clock. While the bar's search is open the
/// theme's style holds, as today's (`PeerInfoHeaderNode`): search lays the page colour over the top. Over the expanded
/// photo it is light on every look (F §2.2); a search collapses the photo first, so the two never meet.
public func profileStatusBarIsLight(hasGradient: Bool, isSearching: Bool, panesMinY: CGFloat?, statusBlocks: [CGRect], isOverPhoto: Bool = false) -> Bool {
    if isOverPhoto {
        return true
    }
    guard hasGradient, !isSearching else {
        return false
    }
    guard let panesMinY else {
        return true
    }
    return !statusBlocks.contains(where: { $0.maxY > panesMinY })
}
