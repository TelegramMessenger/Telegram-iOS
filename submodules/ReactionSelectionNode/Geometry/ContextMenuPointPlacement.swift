import Foundation
import CoreGraphics

/// The point a context menu opened at a location (a trackpad's secondary click) is laid out against: the reaction bar
/// hangs above it and the menu opens `spacing` below its 1pt height. It is the pointer's point, moved up when the menu
/// would run past `maxY` and down to `minY`, the highest point that leaves the bar its room above, so the bar and the
/// menu move as one column and never overlap. A menu taller than its room keeps `minY`: it overflows below, rather than
/// moving up under the bar.
public func contextMenuPointAnchorY(pointY: CGFloat, menuHeight: CGFloat, spacing: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGFloat {
    var y = pointY
    if y + 1.0 + spacing + menuHeight > maxY {
        y = maxY - menuHeight - spacing - 1.0
    }
    return max(minY, y)
}
