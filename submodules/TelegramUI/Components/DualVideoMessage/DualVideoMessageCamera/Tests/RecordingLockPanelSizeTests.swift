import XCTest
import CoreGraphics
@testable import DualVideoMessageCamera

/// The lock pill starts a take as a circle as big as the row's buttons, stretches into the capsule (with the chevron)
/// only as the finger slides up, and is the stop's circle once locked.
@available(iOS 17.0, *)
final class RecordingLockPanelSizeTests: XCTestCase {
    func testIsACircleInLineWithTheRowAtTheStart() {
        XCTAssertEqual(RecordingLockPanelView.height(lockProgress: 0.0), RecordingLockPanelView.width)
        XCTAssertEqual(RecordingLockPanelView.height(lockProgress: 0.0), CameraButtonsPanelView.side)
    }

    func testStretchesIntoTheCapsuleAsTheFingerSlidesUp() {
        var last = RecordingLockPanelView.height(lockProgress: 0.0)
        for step in 1 ... 20 {
            let height = RecordingLockPanelView.height(lockProgress: CGFloat(step) / 20.0)
            XCTAssertGreaterThanOrEqual(height, last)
            XCTAssertLessThanOrEqual(height, RecordingLockPanelView.unlockedHeight)
            last = height
        }
        XCTAssertGreaterThan(RecordingLockPanelView.height(lockProgress: 0.15), RecordingLockPanelView.lockedHeight)
        XCTAssertEqual(RecordingLockPanelView.height(lockProgress: 0.35), RecordingLockPanelView.unlockedHeight)
        XCTAssertEqual(RecordingLockPanelView.height(lockProgress: 1.0), RecordingLockPanelView.unlockedHeight)
    }

    func testAPanelsHeightFollowsItsProgressUntilItLocks() {
        let panel = RecordingLockPanelView()
        XCTAssertEqual(panel.preferredHeight, RecordingLockPanelView.lockedHeight)
        panel.lockProgress = 0.5
        XCTAssertEqual(panel.preferredHeight, RecordingLockPanelView.unlockedHeight)
        panel.lockProgress = 0.0
        XCTAssertEqual(panel.preferredHeight, RecordingLockPanelView.lockedHeight)
        panel.lockProgress = 0.6
        panel.settleLocked()
        XCTAssertEqual(panel.preferredHeight, RecordingLockPanelView.lockedHeight)
    }
}
