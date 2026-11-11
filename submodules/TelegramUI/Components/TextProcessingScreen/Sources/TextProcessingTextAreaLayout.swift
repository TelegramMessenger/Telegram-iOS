import Foundation
import CoreGraphics

/// The geometry of a text area's title row and copy button (`TextProcessingTextAreaComponent`). The title row holds the
/// title with its disclosure arrow on the leading side and, in translate and restyle, the Emojify toggle on the trailing
/// side; the copy button sits at the bottom trailing corner of the text, below that row.
struct TextProcessingTextAreaLayout {
    /// The disclosure arrow after the title, with its gap.
    static let titleArrowWidth: CGFloat = 10.0
    /// The gap between the title (and its arrow) and the Emojify toggle.
    static let titleToEmojifySpacing: CGFloat = 8.0
    /// The gap between the copy button and the bottom of the text.
    static let copyButtonBottomInset: CGFloat = 2.0

    /// The width the title may take in a row of `rowWidth`, with the Emojify toggle of `emojifyWidth` beside it.
    static func titleWidth(rowWidth: CGFloat, emojifyWidth: CGFloat?) -> CGFloat {
        var width = rowWidth - titleArrowWidth
        if let emojifyWidth {
            width -= emojifyWidth + titleToEmojifySpacing
        }
        return max(0.0, width)
    }

    /// The height of the text's container, which ends the area: the text's, unless that is too short to hold the copy
    /// button. The button is anchored to the text's bottom edge, so a text shorter than the button (an empty result)
    /// would lift it into the title row, over the Emojify toggle.
    static func textContainerHeight(textHeight: CGFloat, copyButtonHeight: CGFloat?) -> CGFloat {
        guard let copyButtonHeight else {
            return textHeight
        }
        return max(textHeight, copyButtonHeight + copyButtonBottomInset)
    }
}
