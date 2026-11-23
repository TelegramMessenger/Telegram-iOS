import Foundation
import CoreGraphics

/// The sponsored ("Ad") badge of a global search result: a capsule with the localized label and a ⋮, drawn at the
/// title's height on the right of the row, and the part of the row the title has to leave to it. The badge is as wide
/// as its label ("Ad", "Реклама", …), so both follow its size.
public enum ContactsPeerItemAdBadgeLayout {
    /// The gap between the end of the title (the icons after it included) and the badge.
    public static let titleSpacing: CGFloat = 8.0

    /// The badge image's frame in a row of `width` whose content is inset by `leftInset` and `rightInset` (the item
    /// params' insets); its button is this frame outset by 11 on every side.
    public static func badgeFrame(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, badgeSize: CGSize) -> CGRect {
        return CGRect(origin: CGPoint(x: width - 20.0 - badgeSize.width - 13.0 - max(0.0, rightInset - leftInset), y: 11.0), size: badgeSize)
    }

    /// How far from the row's right edge the title (the icons after it included) ends: `titleSpacing` clear of the
    /// badge, or further left where the row's own right inset (`contentRightInset`, the badge's share included) keeps
    /// more, as with equal side insets, which shift the content but not the badge.
    public static func titleRightInset(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, badgeSize: CGSize, contentRightInset: CGFloat) -> CGFloat {
        let badgeFrame = self.badgeFrame(width: width, leftInset: leftInset, rightInset: rightInset, badgeSize: badgeSize)
        return max(contentRightInset, width - badgeFrame.minX + self.titleSpacing)
    }
}
