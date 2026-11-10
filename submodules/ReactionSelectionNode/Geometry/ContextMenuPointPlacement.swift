import Foundation
import CoreGraphics

/// The point a context menu opened at a location (a trackpad's secondary click) is laid out against, a 1pt-tall rect:
/// the reaction bar hangs above it and the menu opens `spacing` below it. It is the pointer's point, moved up when the
/// menu would run past `maxY` and down to `minY`, the highest point that leaves the bar its room above, so the bar and
/// the menu move as one column and never overlap. The bar keeps its room before the menu its bottom: a menu taller
/// than `maxY - minY - 1 - spacing` keeps `minY` and runs past `maxY` (the context controller opens it at its top and
/// scrolls the rest into view).
public func contextMenuPointAnchorY(pointY: CGFloat, menuHeight: CGFloat, spacing: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGFloat {
    var y = pointY
    if y + 1.0 + spacing + menuHeight > maxY {
        y = maxY - menuHeight - spacing - 1.0
    }
    return max(minY, y)
}
