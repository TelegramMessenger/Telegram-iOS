import XCTest
import CoreGraphics
@testable import ChatControllerInteraction

final class ChatHistoryEndScrollTests: XCTestCase {
    // A rotated list 800 high with a 100 inset at either end: the visible area runs from 100 (the input panel) to 700 (the
    // top of the screen), 600 high.
    private let visibleTop: CGFloat = 700.0
    private let visibleHeight: CGFloat = 600.0

    private func landsAtTop(_ frame: CGRect?) -> Bool {
        return chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: frame, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight)
    }

    private func row(top: CGFloat, height: CGFloat) -> CGRect {
        return CGRect(x: 0.0, y: top - height, width: 320.0, height: height)
    }

    func testANewestMessageNotLoadedLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(nil))
    }

    func testATallNewestMessageBelowTheTopLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(self.row(top: 300.0, height: 900.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 698.0, height: 900.0)))
    }

    func testATallNewestMessageWhoseTopIsReachedGoesToTheEnd() {
        // Landed by the first tap: the second goes to the end.
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0)))
        // Rounding of the landing.
        XCTAssertFalse(self.landsAtTop(self.row(top: 699.5, height: 900.0)))
        // Scrolled into it.
        XCTAssertFalse(self.landsAtTop(self.row(top: 1000.0, height: 900.0)))
    }

    func testANewestMessageThatFitsGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 200.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 600.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 300.0, height: 601.0)))
    }

    func testFitsVisibleArea() {
        XCTAssertTrue(chatHistoryRowFitsVisibleArea(height: 600.0, visibleHeight: 600.0))
        XCTAssertFalse(chatHistoryRowFitsVisibleArea(height: 600.5, visibleHeight: 600.0))
    }
}
