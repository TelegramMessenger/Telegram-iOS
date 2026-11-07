import Foundation
import CoreGraphics

// The go-down button's scroll to the end of the rotated chat history: frames and edges are in list space, where the top of
// the screen is the list's bottom (`visibleTop`, the list's height less its bottom inset) and a row's top is its frame's
// maxY. `visibleHeight` is the visible area between the top panels and the input panel.

// Whether a row of `height` fits the visible area. A newest message that does not can land with its top at the top of
// the visible area (`chatHistoryEndScrollLandsAtNewestMessageTop`); one that does lands at the end of the history.
public func chatHistoryRowFitsVisibleArea(height: CGFloat, visibleHeight: CGFloat) -> Bool {
    return height <= visibleHeight + CGFloat.ulpOfOne
}

// Whether the go-down button lands at the top of the newest message rather than at the end. `newestMessageFrame` is the
// row of the history's newest message when it is on screen, nil when it is not loaded: then it is below the screen and
// its height is not known yet. On screen, it lands at the top only of a row taller than the visible area whose top is
// still below the visible area, under the input panel: once that top is on screen (it was scrolled into view, or the
// first tap has landed there) or above it (the message is being read), the button goes to the end in one tap. The
// message's top is the row's less `newestMessageDateHeaderInset`, the space the row keeps above it for the date header
// the first message of a day carries: that header showing over the input panel does not show the message's start. A
// live draft (a streamed reply still coming in) always goes to the end: it grows past the newest edge, where its reader
// follows it.
public func chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: CGRect?, newestMessageDateHeaderInset: CGFloat = 0.0, newestMessageIsLiveDraft: Bool = false, visibleTop: CGFloat, visibleHeight: CGFloat) -> Bool {
    if newestMessageIsLiveDraft {
        return false
    }
    guard let frame = newestMessageFrame else {
        return true
    }
    let visibleBottom = visibleTop - visibleHeight
    return frame.maxY - newestMessageDateHeaderInset <= visibleBottom + 1.0 && !chatHistoryRowFitsVisibleArea(height: frame.height, visibleHeight: visibleHeight)
}

// After a scroll aimed at the newest message's top before its height was known (it was not loaded): whether it goes on to
// the end, where the list's edge would have stopped it without a row after it. So it does for a row that fits the visible
// area, and for a live draft (`chatHistoryEndScrollLandsAtNewestMessageTop`).
public func chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: CGFloat, newestMessageIsLiveDraft: Bool, visibleHeight: CGFloat) -> Bool {
    return newestMessageIsLiveDraft || chatHistoryRowFitsVisibleArea(height: newestMessageHeight, visibleHeight: visibleHeight)
}
