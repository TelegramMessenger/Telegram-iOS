import XCTest
import DualVideoMessageCamera

/// The dual recording is behind a Debug Settings switch (off by default), a server killswitch and iOS 17.
final class DualVideoMessageAvailabilityTests: XCTestCase {
    func testOffByDefault() {
        XCTAssertFalse(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: false, killswitchValue: nil, isIOS17OrLater: true))
    }

    func testOnWithoutKillswitch() {
        XCTAssertTrue(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: true, killswitchValue: nil, isIOS17OrLater: true))
    }

    func testKillswitchAnyValueWins() {
        XCTAssertFalse(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: true, killswitchValue: false, isIOS17OrLater: true))
        XCTAssertFalse(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: true, killswitchValue: 0, isIOS17OrLater: true))
        XCTAssertFalse(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: true, killswitchValue: "x", isIOS17OrLater: true))
    }

    func testNeedsIOS17() {
        XCTAssertFalse(DualVideoMessageAvailability.isRecordingEnabled(isSwitchOn: true, killswitchValue: nil, isIOS17OrLater: false))
    }

    func testKillswitchKey() {
        XCTAssertEqual(DualVideoMessageAvailability.killswitchKey, "ios_killswitch_disable_dual_video_messages")
    }
}
