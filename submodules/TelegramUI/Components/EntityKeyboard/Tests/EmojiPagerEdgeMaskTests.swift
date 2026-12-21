import XCTest
import CoreGraphics
@testable import EntityKeyboard

// The emoji pager's edge mask under a pack icon row laid out inside the keyboard (the story editor's caption, whose
// row is 45pt): nothing scrolled up behind the row may show through it.
final class EmojiPagerEdgeMaskTests: XCTestCase {
    private let size = CGSize(width: 402.0, height: 300.0)

    private func softFrames(topPanelHeight: CGFloat) -> (gradient: CGRect, gradientFill: CGRect, fill: CGRect) {
        return emojiPagerEdgeMaskFrames(
            size: self.size,
            topPanelHeight: topPanelHeight,
            bottomPanelHeight: 0.0,
            isHard: false
        )
    }

    // The soft fade starts at the row's bottom. Before, it started 26.4pt from the top of the keyboard whatever the
    // row's height, so the lower part of a 45pt row showed the content behind it (a locked pack's "Unlock" button).
    func testFadeStartsAtTheBottomOfTheRow() {
        for topPanelHeight in [40.0, 45.0, 52.0] as [CGFloat] {
            let frames = self.softFrames(topPanelHeight: topPanelHeight)
            let fadeStart = frames.gradient.minY + frames.gradient.height * emojiPagerEdgeMaskFadeStart
            XCTAssertEqual(fadeStart, topPanelHeight, accuracy: 0.001)
            // At rest the content below the row is shown in full, but never what is behind the row.
            XCTAssertEqual(frames.gradientFill.minY, topPanelHeight)
            XCTAssertGreaterThanOrEqual(frames.fill.minY, topPanelHeight)
        }
    }

    // The fill starts where the gradient ends. Before, a row taller than 40pt left a fully transparent strip between
    // them that cut through the section header right below the row.
    func testNoGapBetweenTheFadeAndTheFill() {
        for topPanelHeight in [0.0, 40.0, 45.0, 52.0] as [CGFloat] {
            let frames = self.softFrames(topPanelHeight: topPanelHeight)
            XCTAssertEqual(frames.fill.minY, frames.gradient.maxY)
            XCTAssertEqual(frames.gradientFill.maxY, frames.gradient.maxY)
            XCTAssertEqual(frames.fill.maxY, self.size.height)
        }
    }

    // The hard edge (the chat input's) is unchanged: content shows from the row's bottom down to the bottom panel.
    func testHardEdgeIsUnchanged() {
        let frames = emojiPagerEdgeMaskFrames(
            size: self.size,
            topPanelHeight: 45.0,
            bottomPanelHeight: 30.0,
            isHard: true
        )
        XCTAssertEqual(frames.fill, CGRect(x: 0.0, y: 45.0, width: 402.0, height: 225.0))
        XCTAssertEqual(frames.gradient, CGRect(x: 0.0, y: 0.0, width: 402.0, height: 66.0))
        XCTAssertEqual(frames.gradientFill, frames.gradient)
    }
}
