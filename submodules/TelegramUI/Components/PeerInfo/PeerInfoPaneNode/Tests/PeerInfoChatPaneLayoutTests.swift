import XCTest
import UIKit
import PeerInfoPaneNode

/// A profile chat tab's layout (Saved, Polls). With the profile's wallpaper the chat spans its pane and a portal of that
/// wallpaper shows in the chat's area below the tab strip, clipped there as the chat's own wallpaper was (the user,
/// 2026-11-17); the portal sits at the pane's origin, so once the tabs pin it lines up with the wallpaper revealed
/// behind the bar and the strip. Without it (today's screen) the chat starts below the strip on its own wallpaper.
final class PeerInfoChatPaneLayoutTests: XCTestCase {
    private let size = CGSize(width: 400.0, height: 900.0)

    func testTodaysScreenKeepsTheChatBelowTheStrip() {
        let layout = peerInfoChatPaneLayout(size: self.size, topInset: 166.0, navigationHeight: 100.0, hasExternalWallpaper: false)
        XCTAssertEqual(layout.chatFrame, CGRect(x: 0.0, y: 166.0, width: 400.0, height: 734.0))
        XCTAssertEqual(layout.chatTopInset, 0.0)
        XCTAssertNil(layout.wallpaperClipFrame)
        XCTAssertNil(layout.wallpaperPortalFrame)
    }

    func testWithTheProfilesWallpaperTheChatSpansThePaneOverItsClippedWallpaper() {
        let layout = peerInfoChatPaneLayout(size: self.size, topInset: 166.0, navigationHeight: 100.0, hasExternalWallpaper: true)
        XCTAssertEqual(layout.chatFrame, CGRect(x: 0.0, y: 0.0, width: 400.0, height: 900.0))
        XCTAssertEqual(layout.chatTopInset, 166.0)
        XCTAssertEqual(layout.wallpaperClipFrame, CGRect(x: 0.0, y: 166.0, width: 400.0, height: 734.0))
        XCTAssertEqual(layout.wallpaperPortalFrame, CGRect(x: 0.0, y: -166.0, width: 400.0, height: 900.0))
    }

    /// The Saved tab's search hides the strip (the top inset is the bar's) and shows its field below the bar: the
    /// history starts below the field, not against it (the user, 2026-11-17).
    func testSearchKeepsTheHistoryBelowTheSearchField() {
        let layout = peerInfoChatPaneLayout(size: self.size, topInset: 100.0, navigationHeight: 120.0, hasExternalWallpaper: true)
        XCTAssertEqual(layout.chatTopInset, 120.0)
    }
}
