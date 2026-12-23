import XCTest
import UIKit
import Display
import PeerInfoPaneNode

/// A profile chat tab's layout (Saved, Polls). With the profile's wallpaper the chat spans its pane and a portal of that
/// wallpaper shows in the chat's area below the tab strip, clipped there (the user, 2026-11-17). The portal matches the
/// wallpaper's position: the tab shows the part of the profile's one screen-fixed wallpaper under it, wherever the tab
/// is (the user, 2026-11-18: a copy that moved with the tab read as a second wallpaper). Without it (today's screen) the
/// chat starts below the strip on its own wallpaper.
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
        // The portal fills its clip; where it shows the wallpaper is the wallpaper's own position on the screen.
        XCTAssertEqual(layout.wallpaperPortalFrame, CGRect(x: 0.0, y: 0.0, width: 400.0, height: 734.0))
    }

    /// The profile lays its tabs out on every step of the page's scroll, and a chat tab passed the same layout on each laid
    /// the whole chat out every frame: a cost, and each pass reported a flight's destination to the chat's go-to-newest
    /// button (the user, 2026-11-18). The chat is laid out only with a layout other than the one it has.
    func testTheChatIsLaidOutOnlyWithANewLayout() {
        let layout = ContainerViewLayout(size: CGSize(width: 400.0, height: 900.0), metrics: LayoutMetrics(widthClass: .compact, heightClass: .compact, orientation: nil), deviceMetrics: .iPhone18Pro, intrinsicInsets: UIEdgeInsets(top: 166.0, left: 0.0, bottom: 34.0, right: 0.0), safeInsets: UIEdgeInsets(top: 170.0, left: 0.0, bottom: 34.0, right: 0.0), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
        var gate = PeerInfoChatLayoutGate()
        XCTAssertTrue(gate.admits(layout), "the first layout")
        XCTAssertFalse(gate.admits(layout), "the same layout again")
        var taller = layout
        taller.intrinsicInsets.top = 100.0
        XCTAssertTrue(gate.admits(taller), "a new inset")
        XCTAssertTrue(gate.admits(layout), "back to the first")
        XCTAssertFalse(gate.admits(layout))
    }

    /// The Saved tab's search hides the strip (the top inset is the bar's) and shows its field below the bar: the
    /// history starts below the field, not against it (the user, 2026-11-17).
    func testSearchKeepsTheHistoryBelowTheSearchField() {
        let layout = peerInfoChatPaneLayout(size: self.size, topInset: 100.0, navigationHeight: 120.0, hasExternalWallpaper: true)
        XCTAssertEqual(layout.chatTopInset, 120.0)
    }
}
