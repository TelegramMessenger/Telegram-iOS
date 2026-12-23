import Foundation
import CoreGraphics

/// The point a context menu opened at a location (a trackpad's secondary click) is laid out against, a 1pt-tall rect:
/// the reaction bar hangs above it and the menu opens `spacing` below it. It is the pointer's point, moved up when the
/// menu would run past `maxY` and down to `minY`, the highest point that leaves the bar its room above, so the bar and
/// the menu move as one column and never overlap. The bar keeps its room before the menu its bottom: a menu taller
/// than `maxY - minY - 1 - spacing` keeps `minY` and runs past `maxY`, so `contextMenuPointLayout` limits the menu to
/// that height.
public func contextMenuPointAnchorY(pointY: CGFloat, menuHeight: CGFloat, spacing: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGFloat {
    var y = pointY
    if y + 1.0 + spacing + menuHeight > maxY {
        y = maxY - menuHeight - spacing - 1.0
    }
    return max(minY, y)
}

/// The tallest a menu opened at a point may be: the room between the highest point its reaction bar allows (`minY`) and
/// the bottom margin (`maxY`). A taller menu scrolls inside that height.
public func contextMenuPointMenuMaxHeight(spacing: CGFloat, minY: CGFloat, maxY: CGFloat) -> CGFloat {
    return max(0.0, maxY - minY - 1.0 - spacing)
}

/// Where a context menu opened at a location (a trackpad's secondary click) goes: the point its reaction bar hangs from
/// (`contextMenuPointAnchorY`) and the menu's frame below it. The menu is no taller than its room
/// (`contextMenuPointMenuMaxHeight`; a taller one scrolls inside it) and starts at `menuX`, just right of the pointer,
/// moved left to keep `maxX` and then right to keep `minX`. Within those margins the bar and the menu stay on screen and
/// never overlap.
public func contextMenuPointLayout(pointY: CGFloat, menuX: CGFloat, menuSize: CGSize, spacing: CGFloat, minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) -> (anchorY: CGFloat, menuFrame: CGRect) {
    let menuHeight = min(menuSize.height, contextMenuPointMenuMaxHeight(spacing: spacing, minY: minY, maxY: maxY))
    let anchorY = contextMenuPointAnchorY(pointY: pointY, menuHeight: menuHeight, spacing: spacing, minY: minY, maxY: maxY)
    let x = max(minX, min(maxX - menuSize.width, menuX))
    return (anchorY, CGRect(origin: CGPoint(x: x, y: anchorY + 1.0 + spacing), size: CGSize(width: menuSize.width, height: menuHeight)))
}

/// How tall an actions stack's item shows when the stack may be no taller than `maxHeight` (nil: no limit): its content
/// height, or what the limit leaves after the tip below it (`tipExtent`, the tip and its spacing; 0 without one), the
/// rest scrolling inside.
public func contextMenuStackItemVisibleHeight(contentHeight: CGFloat, maxHeight: CGFloat?, tipExtent: CGFloat) -> CGFloat {
    guard let maxHeight else {
        return contentHeight
    }
    return min(contentHeight, max(0.0, maxHeight - tipExtent))
}
