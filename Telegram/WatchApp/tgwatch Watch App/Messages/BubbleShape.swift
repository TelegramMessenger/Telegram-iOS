import CoreGraphics
import SwiftUI

/// Single source of truth for message-bubble geometry. Every bubble surface
/// (text, voice, audio, document, poll, photo, video, map) clips/fills to this
/// radius; fill-chrome bubbles also enforce the minimum so a one-word message
/// renders as a 28×28 pill (radius == half-size → circular ends).
enum BubbleShape {
    static let cornerRadius: CGFloat = 16
    /// Minimum bubble edge (min-width and min-height). Equals `2 × cornerRadius`
    /// so a one-word fill-chrome bubble renders as a circle/pill rather than a
    /// rounded-rect with concave-looking corners.
    static let minSize: CGFloat = 32
    /// Message body / caption type, 17pt as in the watch design (fixed, like the bubble
    /// colours — the chat is tuned as a unit rather than scaling with Dynamic Type).
    static let textFont: Font = .system(size: 17)
}
