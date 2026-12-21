import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// While a finger holds the chat's record button, a tap on the lock with another finger locks the take, as sliding up to
/// it does; once locked, a tap on it is the stop.
@available(iOS 17.0, *)
final class DualVideoMessageLockTapTests: XCTestCase {
    // MARK: When a tap locks

    func testATapLocksAHeldTake() {
        XCTAssertTrue(DualVideoMessageCameraController.lockTapLocks(isHeld: true, hasPaywall: false))
    }

    func testATapLocksNothingOnceTheTakeIsNotHeld() {
        // (Locked, the tap is the stop; stopping, in the preview or going, there is nothing to lock.)
        XCTAssertFalse(DualVideoMessageCameraController.lockTapLocks(isHeld: false, hasPaywall: false))
    }

    func testATapLocksNothingUnderThePaywall() {
        XCTAssertFalse(DualVideoMessageCameraController.lockTapLocks(isHeld: true, hasPaywall: true))
    }

    // MARK: What the lock does with a tap

    // (The stop is counted with a `UIAction`, which the control runs itself: the test process has no application to
    // deliver a target's action.)

    func testTheUnlockedLockReportsATapAndStopsNothing() {
        let panel = RecordingLockPanelView()
        var stops = 0
        panel.stopButton.addAction(UIAction { _ in
            stops += 1
        }, for: .touchUpInside)
        var lockTaps = 0
        panel.onLockTap = {
            lockTaps += 1
        }

        panel.tapped()

        XCTAssertEqual(lockTaps, 1)
        XCTAssertEqual(stops, 0)
    }

    func testTheLockedLockIsTheStop() {
        let panel = RecordingLockPanelView()
        var stops = 0
        panel.stopButton.addAction(UIAction { _ in
            stops += 1
        }, for: .touchUpInside)
        var lockTaps = 0
        panel.onLockTap = {
            lockTaps += 1
        }
        panel.setLocked(true)

        panel.tapped()

        XCTAssertEqual(lockTaps, 0)
        XCTAssertEqual(stops, 1)
    }
}
