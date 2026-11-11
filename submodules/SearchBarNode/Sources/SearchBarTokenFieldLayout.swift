import Foundation
import CoreGraphics

/// Where the search field's tokens stand against its field editor, a `UIScrollView` whose left content inset is the
/// tokens' width so that the text starts after them. The tokens' container follows the field editor's scrolling.
///
/// UIKit scrolls the field editor so that the caret keeps `caretMargin` clear of that inset (its
/// `scrollSelectionToVisible`): an unscrolled field rests at `-(contentInset.left + caretMargin)`, not at
/// `-contentInset.left`. The tokens start `caretMargin` left of their container, so that in that rest the first one
/// starts at the clipping edge. Every offset the field sets itself must be that rest or step towards it: at
/// `-contentInset.left` the first token is cut by `caretMargin`, and while the field has text whose caret is visible
/// UIKit leaves it there. Without tokens (no inset) the rest is 0.
enum SearchBarTokenFieldLayout {
    static let caretMargin: CGFloat = 8.0

    /// The first token's x in the tokens' container.
    static let firstTokenX: CGFloat = -caretMargin

    /// The field editor's content offset for a text that is not scrolled. Without tokens (no inset) the field keeps
    /// the zero offset it has always set (`layoutTokens` writes it), there being no token to clear.
    static func restingContentOffsetX(contentInsetLeft: CGFloat) -> CGFloat {
        if contentInsetLeft.isZero {
            return 0.0
        }
        return -(contentInsetLeft + caretMargin)
    }

    /// The tokens' container's x in the clipping node for the field editor's scroll position.
    static func tokenContainerX(contentOffsetX: CGFloat, contentInsetLeft: CGFloat) -> CGFloat {
        return -contentOffsetX - contentInsetLeft
    }

    /// The tokens' container's x while the field has never been edited (no field editor scrolls it): where it rests.
    static let notEditingTokenContainerX: CGFloat = caretMargin

    /// How far right of its rect the text starts while the field has never been edited: where it rests.
    static func notEditingTextOffset(tokensWidth: CGFloat) -> CGFloat {
        return tokensWidth + caretMargin
    }

    /// The content offset after a deletion that leaves the text narrower than the field: it steps back towards the
    /// resting offset, 5 points a deletion. Nil when it is there already.
    static func contentOffsetXAfterDeletion(contentOffsetX: CGFloat, contentInsetLeft: CGFloat) -> CGFloat? {
        let restingContentOffsetX = self.restingContentOffsetX(contentInsetLeft: contentInsetLeft)
        if contentOffsetX > restingContentOffsetX {
            return max(contentOffsetX - 5.0, restingContentOffsetX)
        } else {
            return nil
        }
    }
}
