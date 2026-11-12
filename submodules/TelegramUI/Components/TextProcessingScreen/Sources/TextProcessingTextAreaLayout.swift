import Foundation
import CoreGraphics

/// The geometry of a text area's title row and copy button (`TextProcessingTextAreaComponent`). The title row holds the
/// title with its disclosure arrow on the leading side and, in translate and restyle, the Emojify toggle on the trailing
/// side; the copy button sits at the bottom trailing corner of the text, below that row.
enum TextProcessingTextAreaLayout {
    /// The gap between the title and its disclosure arrow.
    static let titleArrowSpacing: CGFloat = 2.0
    /// The disclosure arrow's largest width.
    static let titleArrowMaxWidth: CGFloat = 8.0
    /// The room kept after the title for the arrow, whether or not the arrow is shown.
    static let titleArrowWidth: CGFloat = titleArrowSpacing + titleArrowMaxWidth
    /// The gap between the title (and its arrow) and the Emojify toggle.
    static let titleToEmojifySpacing: CGFloat = 8.0
    /// Where the text starts, below the title row's top.
    static let titleRowAdvance: CGFloat = 25.0
    /// The gap between the copy button and the bottom of the text.
    static let copyButtonBottomInset: CGFloat = 2.0
    /// The least gap between the title row (the title and the Emojify toggle) and the copy button.
    static let copyButtonMinimumSpacingBelowTitleRow: CGFloat = 2.0

    /// The width the title may take in a row of `rowWidth`, with the Emojify toggle of `emojifyWidth` beside it.
    static func titleWidth(rowWidth: CGFloat, emojifyWidth: CGFloat?) -> CGFloat {
        var width = rowWidth - titleArrowWidth
        if let emojifyWidth {
            width -= emojifyWidth + titleToEmojifySpacing
        }
        return max(0.0, width)
    }

    /// The copy button's top: it is anchored to the bottom edge of the text's container.
    static func copyButtonMinY(textContainerMaxY: CGFloat, copyButtonHeight: CGFloat) -> CGFloat {
        return textContainerMaxY - copyButtonHeight - copyButtonBottomInset
    }

    /// The height of the text's container, which ends the area: the text's, unless that is too short to keep the copy
    /// button below a title row of `titleRowHeight`. The button is anchored to the text's bottom edge, so a text shorter
    /// than one line (an empty result) would lift it into the row, over the Emojify toggle; one line already clears it.
    static func textContainerHeight(textHeight: CGFloat, copyButtonHeight: CGFloat?, titleRowHeight: CGFloat) -> CGFloat {
        guard let copyButtonHeight else {
            return textHeight
        }
        let minimumCopyButtonMinY = titleRowHeight + copyButtonMinimumSpacingBelowTitleRow
        return max(textHeight, minimumCopyButtonMinY + copyButtonHeight + copyButtonBottomInset - titleRowAdvance)
    }
}
