import Foundation
import CoreGraphics

/// The feed's text sizes at the app's text size (Settings ▸ Appearance ▸ Text Size, which follows the system's
/// Dynamic Type while "Use System Text Size" is on). Every font and every measure set by one has its design value at
/// the default text size, whose base is 17 pt; at another size it is scaled by base / 17, rounded down for a font as
/// the chat list's are (`ChatListItem`: `itemListBaseFontSize * 15 / 17`). Compact rows and the feed's other rows
/// follow the lists' text size; an expanded post's channel line follows the chats', as its text below it does (a chat
/// bubble). Thumbnails, the expanded avatar and the gallery keep their sizes.
public struct NewsFeedTypography: Equatable {
    /// The design values' base.
    public static let designBaseSize: CGFloat = 17.0
    /// The default text size: every value as designed.
    public static let standard = NewsFeedTypography(baseSize: NewsFeedTypography.designBaseSize)

    /// The text size's base: `PresentationFontSize.baseDisplaySize`, 14…26 pt.
    public let baseSize: CGFloat

    public init(baseSize: CGFloat) {
        self.baseSize = max(1.0, baseSize)
    }

    public var scale: CGFloat {
        return self.baseSize / NewsFeedTypography.designBaseSize
    }

    /// A font size designed at `designSize`.
    public func fontSize(_ designSize: CGFloat) -> CGFloat {
        return floor(designSize * self.scale)
    }

    /// A measure that holds text (a line's height, a chip's), designed at `designValue`: never shorter than its text.
    public func lineMeasure(_ designValue: CGFloat) -> CGFloat {
        return ceil(designValue * self.scale)
    }
}
