import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// The recording's row (flash … stop, with "play once" over the stop) keeps the same inset on each side: the flash on
/// the chat's input row's left edge, the stop's right edge on its right one, as the preview's trash and "continue
/// recording" do. Centred over the record button, the stop reached 6 pt further out than the flash (2 pt from an
/// iPhone 16e's edge against 8).
@available(iOS 17.0, *)
final class DualVideoMessageControlRowInsetsTests: XCTestCase {
    func testTheStopKeepsTheFlashsInsetOnTheOtherSide() {
        // iPhone 16e: 390 pt, the chat's input row 8 pt in from each side.
        let row = CGRect(x: 8.0, y: 700.0, width: 374.0, height: 40.0)
        let stopRight = DualVideoMessageCameraController.stopCenterX(inputRow: row) + RecordingLockPanelView.width / 2.0
        XCTAssertEqual(stopRight, row.maxX)
        XCTAssertEqual(390.0 - stopRight, row.minX)
    }

    func testOnTheDesignsRowToo() {
        // The Figma's 402 pt screen: the row 34 pt in.
        let row = CGRect(x: 34.0, y: 800.0, width: 334.0, height: 40.0)
        let stopRight = DualVideoMessageCameraController.stopCenterX(inputRow: row) + RecordingLockPanelView.width / 2.0
        XCTAssertEqual(402.0 - stopRight, 34.0)
    }
}
