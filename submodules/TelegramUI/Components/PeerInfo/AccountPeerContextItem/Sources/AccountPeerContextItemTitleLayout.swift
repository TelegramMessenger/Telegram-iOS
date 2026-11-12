import Foundation
import CoreGraphics

/// Where an account row of the account switcher draws its name and the badge after it (emoji status or Premium star).
///
/// A name that fits is laid out as is, with the badge after it. A longer one is not truncated with an ellipsis: it is
/// clipped and fades out over its last `fadeWidth` points. In left-to-right text the fade runs up to the badge, which
/// keeps the position it has after the longest name that fits, and is fully transparent at its leading edge; a
/// right-to-left name keeps its start next to the badge and fades out at its end, on the left.
public struct AccountPeerContextItemTitleLayout: Equatable {
    /// A horizontal fade within `clipFrame`, from fully opaque at `startX` to fully transparent at `endX`, its alpha
    /// following `fadeAlpha(at:)` in between.
    public struct Fade: Equatable {
        public let startX: CGFloat
        public let endX: CGFloat
        
        public init(startX: CGFloat, endX: CGFloat) {
            self.startX = startX
            self.endX = endX
        }
    }
    
    /// The fade's length: about three letters of the 17 pt name at the default text size, so the name has visibly gone
    /// before the badge.
    public static let fadeWidth: CGFloat = 32.0
    /// Where the fade's alpha is sampled, from its opaque start (0) to its transparent end (1).
    public static let fadeLocations: [CGFloat] = [0.0, 0.25, 0.5, 0.75, 1.0]
    /// The fade's alpha at each of `fadeLocations`.
    public static let fadeAlphas: [CGFloat] = AccountPeerContextItemTitleLayout.fadeLocations.map(AccountPeerContextItemTitleLayout.fadeAlpha(at:))
    
    /// The fade's alpha at `location` (0 is its opaque start, 1 its transparent end): `(1 - location)²`. It falls
    /// faster than a linear fade, so the last points before the badge are almost invisible: 6% a quarter of the way
    /// from the end, where a linear fade is still at 25%.
    public static func fadeAlpha(at location: CGFloat) -> CGFloat {
        let remaining = 1.0 - max(0.0, min(1.0, location))
        return remaining * remaining
    }
    /// The gap between the name and the badge after it.
    public static let badgeSpacing: CGFloat = 2.0
    
    /// The part of the row the name is clipped to.
    public let clipFrame: CGRect
    /// The text's frame within `clipFrame`.
    public let textFrame: CGRect
    /// The fade at the name's end, nil when the name fits; `endX` is less than `startX` for a right-to-left name.
    public let fade: Fade?
    /// The badge's frame in the row, or nil without a badge.
    public let badgeFrame: CGRect?
    
    /// - Parameters:
    ///   - textOrigin: Where the name starts in the row.
    ///   - availableWidth: The width the name may take before the badge.
    ///   - textSize: The name's size laid out on one line without a width limit.
    ///   - isRTL: Whether the name is right-to-left text.
    ///   - badgeSize: The badge's size, or nil without one.
    public init(textOrigin: CGPoint, availableWidth: CGFloat, textSize: CGSize, isRTL: Bool, badgeSize: CGSize?) {
        let availableWidth = max(0.0, availableWidth)
        let visibleWidth = min(textSize.width, availableWidth)
        
        if let badgeSize {
            self.badgeFrame = CGRect(origin: CGPoint(x: textOrigin.x + visibleWidth + AccountPeerContextItemTitleLayout.badgeSpacing, y: textOrigin.y + floor((textSize.height - badgeSize.height) / 2.0)), size: badgeSize)
        } else {
            self.badgeFrame = nil
        }
        
        if textSize.width <= availableWidth || availableWidth.isZero {
            // With no room at all the name is clipped away: a fade over a zero width has no extent.
            self.clipFrame = CGRect(origin: textOrigin, size: CGSize(width: visibleWidth, height: textSize.height))
            self.textFrame = CGRect(origin: CGPoint(), size: textSize)
            self.fade = nil
        } else if isRTL {
            let fadeWidth = min(AccountPeerContextItemTitleLayout.fadeWidth, availableWidth)
            self.clipFrame = CGRect(origin: textOrigin, size: CGSize(width: availableWidth, height: textSize.height))
            self.textFrame = CGRect(origin: CGPoint(x: availableWidth - textSize.width, y: 0.0), size: textSize)
            self.fade = Fade(startX: fadeWidth, endX: 0.0)
        } else {
            var clipWidth = availableWidth
            if self.badgeFrame != nil {
                // The fade ends, fully transparent, at the badge's leading edge.
                clipWidth += AccountPeerContextItemTitleLayout.badgeSpacing
            }
            let fadeWidth = min(AccountPeerContextItemTitleLayout.fadeWidth, clipWidth)
            self.clipFrame = CGRect(origin: textOrigin, size: CGSize(width: clipWidth, height: textSize.height))
            self.textFrame = CGRect(origin: CGPoint(), size: textSize)
            self.fade = Fade(startX: clipWidth - fadeWidth, endX: clipWidth)
        }
    }
}
