import Foundation
import UIKit

/// Where an item's badge starts, in the coordinates of an item `itemWidth` wide: 5pt inside the right edge of the
/// icon's alignment rect (`iconMaxX`), as `_UIBarBadgeView` hangs. On iPad's compact bar (`isCompactBar`, horizontal; also
/// iPhone Duo's unfolded landscape) a badge that would end past the item moves left to end at its edge, and one wider
/// than the item starts at its leading edge, so a long count ("12.3K" on the 56pt compact items) stays within the
/// selection pill's extent along the bar (the lens draws the item's frame) and covers its own icon rather than the next
/// item's. iPhone's bars (the system layout, and the wide one in landscape) keep UIKit's placement whatever the count:
/// clamped, a "12.3K" badge moved 6-10pt with five tabs in portrait, "123.4K" about 7pt in landscape. A vertical bar's
/// neighbours are above and below, so there the badge is never moved.
public func tabBarBadgeOriginX(iconMaxX: CGFloat, badgeWidth: CGFloat, itemWidth: CGFloat, axis: TabBarAxis, isCompactBar: Bool) -> CGFloat {
    let x = iconMaxX - 5.0
    if !isCompactBar {
        return x
    }
    switch axis {
    case .horizontal:
        return max(0.0, min(x, itemWidth - badgeWidth))
    case .vertical:
        return x
    }
}
