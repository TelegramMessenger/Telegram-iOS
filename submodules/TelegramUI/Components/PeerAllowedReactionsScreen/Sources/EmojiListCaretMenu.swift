import Foundation

/// What a tap does in the reaction field, as in a text field: it puts the caret in the gap nearest to it, and a tap on
/// the caret while it is shown opens the edit menu (Select, Select All) instead.
enum EmojiListFieldTapAction: Equatable {
    case placeCaret(Int)
    case showCaretMenu
}

/// `shownCaretPosition` is the caret's position when the touch began, nil if no caret was shown then (the input was
/// inactive, or reactions were selected). A tap that closed the caret menu only closes it, as in a text field.
func emojiListFieldTapAction(tappedCaretPosition: Int, shownCaretPosition: Int?, closedCaretMenu: Bool) -> EmojiListFieldTapAction {
    if !closedCaretMenu, let shownCaretPosition, shownCaretPosition == tappedCaretPosition {
        return .showCaretMenu
    }
    return .placeCaret(tappedCaretPosition)
}

/// The reaction the caret menu's "Select" selects: the one to the right of the caret, or, at the end of the field, the
/// last one.
func emojiListCaretMenuSelectRange(caretPosition: Int, itemCount: Int) -> NSRange? {
    if itemCount <= 0 {
        return nil
    }
    let caretPosition = max(0, min(itemCount, caretPosition))
    if caretPosition < itemCount {
        return NSRange(location: caretPosition, length: 1)
    } else {
        return NSRange(location: itemCount - 1, length: 1)
    }
}
