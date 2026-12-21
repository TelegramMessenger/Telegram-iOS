import XCTest
import TelegramVoip
@testable import TelegramCallsUI

// Debug Settings ▸ "Call video debug controls": the panel's first line names every send override in force.
final class CallVideoDebugOverlayTests: XCTestCase {
    func testHeadlineWithoutOverrides() {
        XCTAssertEqual(
            CallVideoDebugOverlayView.headline(overrides: OngoingCallVideoSendOverrides()),
            "Video debug (tap): codec auto, max default, size camera"
        )
    }

    func testHeadlineNamesTheResolutionLimit() {
        XCTAssertEqual(
            CallVideoDebugOverlayView.headline(overrides: OngoingCallVideoSendOverrides(codec: "H264", maxBitrateKbps: 300, maxResolution: 360)),
            "Video debug (tap): codec H264, max 300 kbps, size ≤360p"
        )
    }
}
