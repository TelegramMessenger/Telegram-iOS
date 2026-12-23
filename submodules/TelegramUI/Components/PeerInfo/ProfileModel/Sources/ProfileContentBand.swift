import CoreGraphics

/// The header and cards' band (spec §4.4, the user's §2.7): on a phone in portrait the band between the safe insets, as
/// since 1a; on wide layouts (landscape, iPad, iPhone Duo unfolded) today's section column, centred, whose cards are at
/// most 674 pt wide (`peerInfoSideInsets`), less the cards' own 16 pt margins. The width alone decides, never the width
/// class: unfolded landscape is a regular-width phone (root `CLAUDE.md`).
public func profileContentBandInsets(width: CGFloat, safeInsetLeft: CGFloat, safeInsetRight: CGFloat) -> (left: CGFloat, right: CGFloat) {
    let base: CGFloat = width >= 320.0 ? max(16.0, floor((width - 674.0) / 2.0)) : 0.0
    let columnInset = base - ProfileHeaderMetrics.cardHorizontalInset
    return (max(safeInsetLeft, columnInset), max(safeInsetRight, columnInset))
}

/// The width the open tab's own navigation content (the Saved tab's search bar) lays out in: the bar's, clear of iPhone
/// Duo's status island beside the bar's row in unfolded portrait (`navigationBarTrailingButtonsInset`), as the profile's
/// own search field is. Without an island, today's `width − left − right`.
public func profilePaneNavigationContentWidth(width: CGFloat, safeInsetLeft: CGFloat, safeInsetRight: CGFloat, trailingButtonsInset: CGFloat) -> CGFloat {
    return max(0.0, width - safeInsetLeft - safeInsetRight - trailingButtonsInset)
}
