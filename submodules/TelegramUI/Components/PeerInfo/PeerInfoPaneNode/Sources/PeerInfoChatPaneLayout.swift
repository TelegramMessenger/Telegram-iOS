import Foundation
import UIKit
import Display

/// A profile chat tab's layout (Saved, Polls; `PeerInfoChatPaneNode`).
public struct PeerInfoChatPaneLayout: Equatable {
    /// The chat's frame in the pane.
    public var chatFrame: CGRect
    /// The chat's layout top inset: its history starts below it.
    public var chatTopInset: CGFloat
    /// With the profile's wallpaper: the area its portal shows, the chat's area below the tab strip (clipped there as the
    /// chat's own wallpaper was).
    public var wallpaperClipFrame: CGRect?
    /// The portal's frame inside that area: all of it. The portal matches the wallpaper's position, so the tab shows the
    /// part of the profile's one screen-fixed wallpaper under it wherever the tab is (scrolled, swiped, pinned).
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
            wallpaperPortalFrame: CGRect(origin: CGPoint(), size: belowStrip.size)
        )
    } else {
        return PeerInfoChatPaneLayout(chatFrame: belowStrip, chatTopInset: 0.0, wallpaperClipFrame: nil, wallpaperPortalFrame: nil)
    }
}

/// Whether a chat tab's chat is laid out again: only with a layout other than the one it has. The profile lays its tabs
/// out on every step of the page's scroll, and passing the chat the same layout each time laid the whole chat out every
/// frame, and each of those passes told the chat's go-to-newest button where a flight would leave it (the user,
/// 2026-11-18). The chat lays itself out for its own changes (`requestLayout`).
public struct PeerInfoChatLayoutGate {
    private var applied: ContainerViewLayout?

    public init() {
    }

    /// True, and remembered, for a layout other than the last one admitted.
    public mutating func admits(_ layout: ContainerViewLayout) -> Bool {
        if self.applied == layout {
            return false
        }
        self.applied = layout
        return true
    }
}
