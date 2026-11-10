import Foundation
import CoreGraphics

// The go-down button's scroll to the end of the rotated chat history: frames and edges are in list space, where the top of
// the screen is the list's bottom (`visibleTop`, the list's height less its bottom inset) and a row's top is its frame's
// maxY. `visibleHeight` is the visible area between the list's insets: from the top panels down to the list's inset at the
// input panel, which also keeps the few points of gap above the panel.

// The frame of a row's message: the row less the space it keeps at its top (its maxY) for the date header the first
// message of a day carries (`ChatMessageItemView.attachedDateHeaderInset`). Scrolls measure and position the message,
// not its row: the header moves to an older message of the same day once that one loads, and a header showing on screen
// does not show the message.
public func chatHistoryMessageFrame(rowFrame: CGRect, dateHeaderInset: CGFloat) -> CGRect {
    return CGRect(x: rowFrame.minX, y: rowFrame.minY, width: rowFrame.width, height: max(0.0, rowFrame.height - dateHeaderInset))
}

// Whether a message of `height` (`chatHistoryMessageFrame`) fits the visible area. A newest message that does not can land
// with its top at the top of the visible area (`chatHistoryEndScrollLandsAtNewestMessageTop`); one that does lands at the
// end of the history.
public func chatHistoryMessageFitsVisibleArea(height: CGFloat, visibleHeight: CGFloat) -> Bool {
    return height <= visibleHeight + CGFloat.ulpOfOne
}

// Whether the go-down button lands at the top of the newest message rather than at the end. `newestMessageRowFrame` is the
// row of the history's newest message when it is on screen, nil when it is not loaded: then it is below the screen and
// its height is not known yet. `newestMessageDateHeaderInset` is the row's date header space (`chatHistoryMessageFrame`).
// On screen, it lands at the top only of a message taller than the visible area none of which is on screen yet: its top
// is still below the visible area. Once any of it is on screen (its top is above the visible area's bottom edge; being
// the newest, the rest of it is below that top), the button goes to the end in one tap. So it does once the first tap
// has landed, the row's top at the top of the visible area, even when a visible area no taller than the date header
// shows none of the message there. A live draft (a streamed reply still coming in) always goes to the end: it grows past
// the newest edge, where its reader follows it.
public func chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageRowFrame: CGRect?, newestMessageDateHeaderInset: CGFloat, newestMessageIsLiveDraft: Bool, visibleTop: CGFloat, visibleHeight: CGFloat) -> Bool {
    if newestMessageIsLiveDraft {
        return false
    }
    guard let rowFrame = newestMessageRowFrame else {
        return true
    }
    let messageFrame = chatHistoryMessageFrame(rowFrame: rowFrame, dateHeaderInset: newestMessageDateHeaderInset)
    if chatHistoryMessageFitsVisibleArea(height: messageFrame.height, visibleHeight: visibleHeight) {
        return false
    }
    if rowFrame.maxY >= visibleTop - 1.0 {
        return false
    }
    let visibleBottom = visibleTop - visibleHeight
    return messageFrame.maxY <= visibleBottom + 1.0
}

// After a scroll aimed at the newest message's top before its height was known (it was not loaded): whether it goes on to
// the end, where the list's edge would have stopped it without a row after it. So it does for a message that fits the
// visible area (`newestMessageHeight` without its date header's space: `chatHistoryMessageFrame`), and for a live draft
// (`chatHistoryEndScrollLandsAtNewestMessageTop`).
public func chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: CGFloat, newestMessageIsLiveDraft: Bool, visibleHeight: CGFloat) -> Bool {
    return newestMessageIsLiveDraft || chatHistoryMessageFitsVisibleArea(height: newestMessageHeight, visibleHeight: visibleHeight)
}
