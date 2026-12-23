import Foundation
import XCTest
@testable import TelegramCallsUI

/// Pins the screencast's frame pacing: at most 60 frames per second from any display rate,
/// nothing while a frame is still being processed, and a repeat of the last frame every half
/// second while the screen does not change.
final class ScreencastFramePacerTests: XCTestCase {
    func test120HzInputYields60() {
        var pacer = ScreencastFramePacer()
        var accepted = 0
        for i in 0 ..< 120 {
            if pacer.shouldAccept(timestamp: Double(i) / 120.0, isPreviousFrameInFlight: false) {
                accepted += 1
            }
        }
        XCTAssertEqual(accepted, 60)
    }

    func test60HzWithJitterKeepsEveryFrame() {
        var pacer = ScreencastFramePacer()
        var timestamp = 0.0
        var offered = 0
        var accepted = 0
        var index = 0
        while timestamp < 1.0 {
            offered += 1
            if pacer.shouldAccept(timestamp: timestamp, isPreviousFrameInFlight: false) {
                accepted += 1
            }
            timestamp += (index % 2 == 0) ? 0.015 : 0.0183
            index += 1
        }
        XCTAssertEqual(accepted, offered)
    }

    func testInFlightFrameIsDropped() {
        var pacer = ScreencastFramePacer()
        XCTAssertTrue(pacer.shouldAccept(timestamp: 0.0, isPreviousFrameInFlight: false))
        XCTAssertFalse(pacer.shouldAccept(timestamp: 0.020, isPreviousFrameInFlight: true))
        XCTAssertTrue(pacer.shouldAccept(timestamp: 0.040, isPreviousFrameInFlight: false))
    }

    func testIdleRepeatAfterHalfSecond() {
        var pacer = ScreencastFramePacer()
        XCTAssertTrue(pacer.shouldAccept(timestamp: 0.0, isPreviousFrameInFlight: false))
        XCTAssertFalse(pacer.shouldRepeatLastFrame(now: 0.4, isPreviousFrameInFlight: false))
        XCTAssertTrue(pacer.shouldRepeatLastFrame(now: 0.5, isPreviousFrameInFlight: false))
        XCTAssertFalse(pacer.shouldRepeatLastFrame(now: 0.7, isPreviousFrameInFlight: false))
        XCTAssertTrue(pacer.shouldRepeatLastFrame(now: 1.0, isPreviousFrameInFlight: false))
        XCTAssertFalse(pacer.shouldRepeatLastFrame(now: 1.5, isPreviousFrameInFlight: true))
    }

    func testNoRepeatBeforeTheFirstFrame() {
        var pacer = ScreencastFramePacer()
        XCTAssertFalse(pacer.shouldRepeatLastFrame(now: 10.0, isPreviousFrameInFlight: false))
    }

    func testStatus() {
        XCTAssertTrue(ScreencastFrameStatus.carriesImage(statusRawValue: 0))
        XCTAssertTrue(ScreencastFrameStatus.carriesImage(statusRawValue: 4))
        for value in [1, 2, 3, 5] {
            XCTAssertFalse(ScreencastFrameStatus.carriesImage(statusRawValue: value))
        }
        XCTAssertFalse(ScreencastFrameStatus.carriesImage(statusRawValue: nil))
    }
}
