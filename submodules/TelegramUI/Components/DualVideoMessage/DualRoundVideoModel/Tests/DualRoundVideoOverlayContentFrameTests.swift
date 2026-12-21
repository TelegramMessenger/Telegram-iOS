import XCTest
import CoreGraphics
@testable import DualRoundVideoModel

/// The floating player's content frame: a plain round video's as before dual messages, a dual one's the whole canvas.
final class DualRoundVideoOverlayContentFrameTests: XCTestCase {
    private let size = CGSize(width: 240.0, height: 240.0)

    func testPlainAtAttachTakesTheSizeWithoutTheOutset() {
        XCTAssertEqual(DualRoundVideoOverlayContentFrame.frame(size: self.size, isDual: false, atAttach: true), CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0))
    }

    func testPlainLaterLayoutsOutsetByHalfAPoint() {
        XCTAssertEqual(DualRoundVideoOverlayContentFrame.frame(size: self.size, isDual: false, atAttach: false), CGRect(x: -0.5, y: -0.5, width: 241.0, height: 241.0))
    }

    func testDualIsTheWholeCanvasBothTimes() {
        XCTAssertEqual(DualRoundVideoOverlayContentFrame.frame(size: self.size, isDual: true, atAttach: true), CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0))
        XCTAssertEqual(DualRoundVideoOverlayContentFrame.frame(size: self.size, isDual: true, atAttach: false), CGRect(x: 0.0, y: 0.0, width: 240.0, height: 240.0))
    }
}
