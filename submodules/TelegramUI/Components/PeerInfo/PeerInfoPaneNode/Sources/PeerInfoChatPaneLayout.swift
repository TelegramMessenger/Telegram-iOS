import Foundation
import UIKit

/// A profile chat tab's layout (Saved, Polls; `PeerInfoChatPaneNode`).
public struct PeerInfoChatPaneLayout: Equatable {
    /// The chat's frame in the pane.
    public var chatFrame: CGRect
    /// The chat's layout top inset: its history starts below it.
    public var chatTopInset: CGFloat
    /// With the profile's wallpaper: the area its portal shows, the chat's area below the tab strip (clipped there as the
    /// chat's own wallpaper was).
    public var wallpaperClipFrame: CGRect?
    /// The portal's frame inside that area: at the pane's origin, so it moves with the tab and, once the tabs pin (the
    /// pane's origin at the screen's top), lines up with the wallpaper revealed behind the bar and the strip.
    public var wallpaperPortalFrame: CGRect?

    public init(chatFrame: CGRect, chatTopInset: CGFloat, wallpaperClipFrame: CGRect?, wallpaperPortalFrame: CGRect?) {
        self.chatFrame = chatFrame
        self.chatTopInset = chatTopInset
        self.wallpaperClipFrame = wallpaperClipFrame
        self.wallpaperPortalFrame = wallpaperPortalFrame
    }
}

/// `topInset`: the pane's (the bar and the tab strip, or the bar alone while the strip is hidden); `navigationHeight`:
/// the bar's content, taller while the Saved tab's search shows its field below the bar. With the profile's wallpaper the
/// chat spans the pane and its history passes under the strip, starting below both; without it (today's screen) the chat
/// starts below the strip on its own wallpaper.
public func peerInfoChatPaneLayout(size: CGSize, topInset: CGFloat, navigationHeight: CGFloat, hasExternalWallpaper: Bool) -> PeerInfoChatPaneLayout {
    let belowStrip = CGRect(x: 0.0, y: topInset, width: size.width, height: max(0.0, size.height - topInset))
    if hasExternalWallpaper {
        return PeerInfoChatPaneLayout(
            chatFrame: CGRect(origin: CGPoint(), size: size),
            chatTopInset: max(topInset, navigationHeight),
            wallpaperClipFrame: belowStrip,
            wallpaperPortalFrame: CGRect(x: 0.0, y: -topInset, width: size.width, height: size.height)
        )
    } else {
        return PeerInfoChatPaneLayout(chatFrame: belowStrip, chatTopInset: 0.0, wallpaperClipFrame: nil, wallpaperPortalFrame: nil)
    }
}
