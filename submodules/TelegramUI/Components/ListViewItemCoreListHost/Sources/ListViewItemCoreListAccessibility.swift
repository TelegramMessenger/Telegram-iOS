import Foundation
import CoreGraphics

/// VoiceOver focused a row of a CoreList (MediaGrid's rule, `MediaGridView.accessibilityItemDidBecomeFocused`): the offset
/// delta that brings the row wholly into the band, with `peek` of the row after it showing in VoiceOver's direction, so
/// the next swipe has an element on screen to move to; nil when the row is inside already. The band is in the same
/// coordinates as the row (the list's view): the part the host does not cover, on screen.
public func coreListAccessibilityReveal(rowMinY: CGFloat, rowMaxY: CGFloat, bandMinY: CGFloat, bandMaxY: CGFloat, forward: Bool, peek: CGFloat = 22.0) -> CGFloat? {
    let minY = bandMinY + (forward ? 0.0 : peek)
    let maxY = bandMaxY - (forward ? peek : 0.0)
    if rowMinY < minY {
        return rowMinY - (bandMinY + peek)
    } else if rowMaxY > maxY {
        return rowMaxY - (bandMaxY - peek)
    }
    return nil
}
