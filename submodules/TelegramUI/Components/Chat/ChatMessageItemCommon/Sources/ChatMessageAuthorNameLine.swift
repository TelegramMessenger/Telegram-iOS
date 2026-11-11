import Foundation
import UIKit

/// The author name's line at the top of a bubble: the name, what leads it (the side panel's title avatar, a
/// verification icon) and what follows it (a gap, the credibility icon, the rank badge, the boost badge, an ad's close
/// button and, without a bubble, the time). The header is as wide as the whole line and the bubble at least as wide as
/// its header, so the name is truncated to what the rest of the line leaves of the content's maximum width. Truncated
/// to the maximum alone, a long name beside a boost badge widened the bubble past the room it keeps for the share
/// button, which then stood partly off the screen.
public struct ChatMessageAuthorNameLine: Equatable {
    /// Before the name.
    public var leadingWidth: CGFloat
    /// After the name, the gap after it included.
    public var trailingWidth: CGFloat
    /// The bubble's text insets, which the name is laid out within.
    public var textInsets: CGFloat
    /// What the header adds for the bubble's insets: the text insets, none in a mosaic. Never more than `textInsets`.
    public var headerInsets: CGFloat

    public init(leadingWidth: CGFloat, trailingWidth: CGFloat, textInsets: CGFloat, headerInsets: CGFloat) {
        self.leadingWidth = leadingWidth
        self.trailingWidth = trailingWidth
        self.textInsets = textInsets
        self.headerInsets = headerInsets
    }

    /// The widest the name may be for the header to stay within `contentMaximumWidth`.
    public func nameMaximumWidth(contentMaximumWidth: CGFloat) -> CGFloat {
        return max(0.0, contentMaximumWidth - self.textInsets - self.leadingWidth - self.trailingWidth)
    }

    /// The header's width for a name laid out at `nameWidth`.
    public func headerWidth(nameWidth: CGFloat) -> CGFloat {
        return self.leadingWidth + nameWidth + self.trailingWidth + self.headerInsets
    }
}
