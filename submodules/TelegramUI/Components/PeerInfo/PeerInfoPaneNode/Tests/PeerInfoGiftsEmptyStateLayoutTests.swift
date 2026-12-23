import XCTest
import UIKit
import PeerInfoPaneNode

final class PeerInfoGiftsEmptyStateLayoutTests: XCTestCase {
    // An iPhone 18 Pro profile's Gifts pane: it starts 114pt above its container (status bar and navigation bar), and
    // its content starts 66pt below that, under the tabs. The duck, "No Matching Gifts" and "View All Gifts" are 230pt
    // tall, above a 92pt bottom panel.
    private let size = CGSize(width: 402.0, height: 988.0)
    private let contentTopInset: CGFloat = 180.0
    private let bottomInset: CGFloat = 92.0
    private let contentHeight: CGFloat = 230.0

    private func layout(visibleHeight: CGFloat) -> PeerInfoGiftsEmptyStateLayout {
        return peerInfoGiftsEmptyStateLayout(size: self.size, contentTopInset: self.contentTopInset, visibleHeight: visibleHeight, bottomInset: self.bottomInset, contentHeight: self.contentHeight)
    }

    func test_expandedPane_centersBelowTheContentTop() {
        // The pane fills the screen under the navigation bar.
        let layout = self.layout(visibleHeight: 874.0)
        XCTAssertEqual(layout.contentMinY, 180.0 + floor((874.0 - 180.0 - 92.0 - 230.0) / 2.0))
        XCTAssertTrue(layout.isVisible)
        XCTAssertGreaterThanOrEqual(layout.contentMinY, layout.clipFrame.minY)
    }

    func test_paneJustFits_isVisibleAtTheContentTop() {
        let layout = self.layout(visibleHeight: 180.0 + 230.0 + 92.0)
        XCTAssertEqual(layout.contentMinY, 180.0)
        XCTAssertTrue(layout.isVisible)
    }

    func test_paneTooShort_isHidden() {
        // The profile scrolled back to its top: only 449pt of the pane are on screen.
        let layout = self.layout(visibleHeight: 449.0)
        XCTAssertLessThan(layout.contentMinY, self.contentTopInset)
        XCTAssertFalse(layout.isVisible)
    }

    func test_clipStartsAtTheContentTop() {
        // The empty state fades out over 0.25s once it no longer fits, while it already sits above the content top:
        // a fast scroll back to the profile's top put the duck over the tabs and the profile's fields
        // (bugs.telegram.org/c/67815). The clip must cut everything above the content top.
        let layout = self.layout(visibleHeight: 449.0)
        XCTAssertEqual(layout.clipFrame.minY, self.contentTopInset)
        XCTAssertEqual(layout.clipFrame.minX, 0.0)
        XCTAssertEqual(layout.clipFrame.width, self.size.width)
        XCTAssertEqual(layout.clipFrame.maxY, self.size.height)
        XCTAssertFalse(layout.clipFrame.contains(CGPoint(x: self.size.width / 2.0, y: layout.contentMinY)))
    }

    func test_contentTopBelowThePane_emptyClip() {
        let layout = peerInfoGiftsEmptyStateLayout(size: CGSize(width: 402.0, height: 100.0), contentTopInset: 180.0, visibleHeight: 100.0, bottomInset: 0.0, contentHeight: 230.0)
        XCTAssertEqual(layout.clipFrame.height, 0.0)
        XCTAssertFalse(layout.isVisible)
    }
}
