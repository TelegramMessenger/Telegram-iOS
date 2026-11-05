import Foundation
import CoreGraphics

// The go-down button's scroll to the end of the rotated chat history: frames and edges are in list space, where the top of
// the screen is the list's bottom (`visibleTop`, the list's height less its bottom inset) and a row's top is its frame's
// maxY. `visibleHeight` is the visible area between the top panels and the input panel.

// Whether a row of `height` fits the visible area. A newest message that does not lands with its top at the top of the
// visible area; one that does lands at the end of the history.
public func chatHistoryRowFitsVisibleArea(height: CGFloat, visibleHeight: CGFloat) -> Bool {
    return height <= visibleHeight + CGFloat.ulpOfOne
}

// Whether the go-down button lands at the top of the newest message rather than at the end. `newestMessageFrame` is the
// row of the history's newest message when it is on screen, nil when it is not loaded: then it is below the screen and
// its height is not known yet. On screen, it lands at the top only of a row taller than the visible area whose top is
// still below the top of the visible area: once that top is there or above it (the first tap has landed, or the message is
// being read), the button goes to the end.
public func chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: CGRect?, visibleTop: CGFloat, visibleHeight: CGFloat) -> Bool {
    guard let frame = newestMessageFrame else {
        return true
    }
    return frame.maxY < visibleTop - 1.0 && !chatHistoryRowFitsVisibleArea(height: frame.height, visibleHeight: visibleHeight)
}
