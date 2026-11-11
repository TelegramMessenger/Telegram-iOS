import SwiftUI

/// Resolved colors for a message-bubble surface, following the watchOS messaging
/// convention (Messages, WhatsApp): incoming bubbles are a neutral dark gray, outgoing
/// bubbles a slightly muted version of the accent blue; both carry white content.
/// Colors are FIXED (non-adaptive) on purpose: watchOS runs this app in permanent dark
/// mode, and both surfaces are tuned against the dark chat wallpaper.
struct BubbleStyle: Equatable {
    let fill: Color
    let content: Color
    let secondary: Color
    let replyBar: Color
    let playFill: Color
    let playIcon: Color

    /// Accent blue, desaturated and darkened a step so a wall of outgoing bubbles
    /// doesn't glare next to the pure-accent chrome (badges, pills, sender names).
    static let outgoingFill = Color(red: 0.22, green: 0.49, blue: 0.80)

    static let incoming = BubbleStyle(
        fill: Color(red: 0.20, green: 0.20, blue: 0.21),
        content: .white,
        secondary: Color.white.opacity(0.6),
        replyBar: .accentColor,
        playFill: .accentColor,
        playIcon: .white
    )
    static let outgoing = BubbleStyle(
        fill: outgoingFill,
        content: .white,
        secondary: Color.white.opacity(0.75),
        replyBar: .white,
        playFill: .white,
        playIcon: outgoingFill
    )

    static func resolve(isOutgoing: Bool) -> BubbleStyle { isOutgoing ? .outgoing : .incoming }
}

#if DEBUG
extension View {
    /// Renders a bubble `#Preview` on the device-accurate dark page so the white incoming
    /// surface is visible (SnapshotPreviews defaults to a light background).
    func bubblePreview() -> some View {
        padding()
            .background(Color.black)
            .environment(\.colorScheme, .dark)
    }
}
#endif
