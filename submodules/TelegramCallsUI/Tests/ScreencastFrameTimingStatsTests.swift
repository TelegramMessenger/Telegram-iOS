import Foundation
import XCTest
@testable import TelegramCallsUI

/// Pins `ScreencastFrameTimingStats`, the in-app screen capture's timing line in the log: how many images
/// ScreenCaptureKit delivered and why the scheduler held some back, their display-time intervals in 1/60 s
/// frame intervals (all images, and the frames sent), how far apart two sent frames were sent against how far
/// apart they were displayed (the capturer stamps a frame when it takes it, not when it was displayed), the
/// delay from display to arrival, and the capturer's conversion time.
final class ScreencastFrameTimingStatsTests: XCTestCase {
    private let f = 1.0 / 60.0

    func testCountsImagesAndWhatTheSchedulerDecided() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: 1.0 / 120.0, at: 0.018, decision: .heldBackTooSoon)
        stats.imageArrived(displayTime: 2.0 / 120.0, at: 0.027, decision: .heldBackInFlight)
        stats.heldBackFrameSent(displayTime: 2.0 / 120.0, at: 0.080)
        XCTAssertEqual(stats.images, 3)
        XCTAssertEqual(stats.sent, 1)
        XCTAssertEqual(stats.sentAfterQuiet, 1)
        XCTAssertEqual(stats.heldBackTooSoon, 1)
        XCTAssertEqual(stats.heldBackInFlight, 1)
    }

    func testDisplayIntervalsAreCountedInFrameIntervals() {
        var stats = ScreencastFrameTimingStats()
        for units in [0.0, 1.0, 2.0, 3.5, 5.5, 9.0, 9.5] {
            stats.imageArrived(displayTime: units * f, at: units * f + 0.010, decision: .send)
        }
        let expected = ScreencastFrameTimingStats.Intervals(half: 1, one: 2, oneAndHalf: 1, two: 1, longer: 1)
        XCTAssertEqual(stats.imageIntervals, expected)
        XCTAssertEqual(stats.sentIntervals, expected)
    }

    func testSentIntervalsSkipTheFramesHeldBack() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: f, at: f + 0.010, decision: .heldBackTooSoon)
        stats.imageArrived(displayTime: 2.0 * f, at: 2.0 * f + 0.010, decision: .send)
        stats.imageArrived(displayTime: 3.0 * f, at: 3.0 * f + 0.010, decision: .send)
        XCTAssertEqual(stats.imageIntervals, ScreencastFrameTimingStats.Intervals(half: 0, one: 3, oneAndHalf: 0, two: 0, longer: 0))
        XCTAssertEqual(stats.sentIntervals, ScreencastFrameTimingStats.Intervals(half: 0, one: 1, oneAndHalf: 0, two: 1, longer: 0))
    }

    func testAHeldBackFrameSentLaterContinuesTheSentIntervals() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: f, at: f + 0.010, decision: .heldBackInFlight)
        stats.heldBackFrameSent(displayTime: f, at: f + 0.070)
        XCTAssertEqual(stats.sentIntervals, ScreencastFrameTimingStats.Intervals(half: 0, one: 1, oneAndHalf: 0, two: 0, longer: 0))
        XCTAssertEqual(stats.sendSkews.count, 1)
        XCTAssertEqual(stats.sendSkews[0], 0.060, accuracy: 0.000001)
    }

    func testSendSkewIsTheSendIntervalMinusTheDisplayInterval() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: f, at: f + 0.014, decision: .send)
        stats.imageArrived(displayTime: 2.0 * f, at: 2.0 * f + 0.008, decision: .send)
        XCTAssertEqual(stats.sendSkews.count, 2)
        XCTAssertEqual(stats.sendSkews[0], 0.004, accuracy: 0.000001)
        XCTAssertEqual(stats.sendSkews[1], -0.006, accuracy: 0.000001)
    }

    func testDisplayToArrivalIsMeasuredForEveryImage() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: f, at: f + 0.014, decision: .heldBackTooSoon)
        stats.imageArrived(displayTime: 2.0 * f, at: 2.0 * f + 0.008, decision: .heldBackInFlight)
        XCTAssertEqual(stats.displayToArrival.count, 3)
        XCTAssertEqual(stats.displayToArrival[0], 0.010, accuracy: 0.000001)
        XCTAssertEqual(stats.displayToArrival[1], 0.014, accuracy: 0.000001)
        XCTAssertEqual(stats.displayToArrival[2], 0.008, accuracy: 0.000001)
    }

    func testAnImageWithoutADisplayTimeBreaksTheIntervals() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: nil, at: f + 0.010, decision: .send)
        stats.imageArrived(displayTime: 2.0 * f, at: 2.0 * f + 0.010, decision: .send)
        XCTAssertEqual(stats.images, 3)
        XCTAssertEqual(stats.imagesWithoutDisplayTime, 1)
        XCTAssertEqual(stats.imageIntervals, ScreencastFrameTimingStats.Intervals())
        XCTAssertEqual(stats.sentIntervals, ScreencastFrameTimingStats.Intervals())
        XCTAssertTrue(stats.sendSkews.isEmpty)
        XCTAssertEqual(stats.displayToArrival.count, 2)
    }

    func testTheSummaryLineAndTheNextWindow() {
        var stats = ScreencastFrameTimingStats()
        stats.imageArrived(displayTime: 0.0, at: 0.010, decision: .send)
        stats.imageArrived(displayTime: f, at: f + 0.010, decision: .send)
        stats.conversionCompleted(duration: 0.003)
        stats.conversionCompleted(duration: 0.005)
        XCTAssertEqual(stats.takeSummary(), "capture timing: images 2 (without display time 0), sent 2 + 0 after quiet, held back 0 in flight + 0 too soon; image intervals 0.5x 0 1x 1 1.5x 0 2x 0 longer 0; sent intervals 0.5x 0 1x 1 1.5x 0 2x 0 longer 0; |send - display interval| ms p50 0.0 p95 0.0 max 0.0; display to arrival ms p50 10.0 p95 10.0 max 10.0; conversion ms p50 3.0 p95 5.0 max 5.0")

        XCTAssertEqual(stats.images, 0)
        XCTAssertEqual(stats.sent, 0)
        XCTAssertTrue(stats.conversions.isEmpty)
        XCTAssertTrue(stats.displayToArrival.isEmpty)
        XCTAssertTrue(stats.sendSkews.isEmpty)

        // The intervals continue from the last window's frames.
        stats.imageArrived(displayTime: 2.0 * f, at: 2.0 * f + 0.010, decision: .send)
        XCTAssertEqual(stats.imageIntervals, ScreencastFrameTimingStats.Intervals(half: 0, one: 1, oneAndHalf: 0, two: 0, longer: 0))
        XCTAssertEqual(stats.sentIntervals, ScreencastFrameTimingStats.Intervals(half: 0, one: 1, oneAndHalf: 0, two: 0, longer: 0))
    }

    func testAnEmptyWindowHasNoPercentiles() {
        var stats = ScreencastFrameTimingStats()
        XCTAssertEqual(stats.takeSummary(), "capture timing: images 0 (without display time 0), sent 0 + 0 after quiet, held back 0 in flight + 0 too soon; image intervals 0.5x 0 1x 0 1.5x 0 2x 0 longer 0; sent intervals 0.5x 0 1x 0 1.5x 0 2x 0 longer 0; |send - display interval| ms p50 - p95 - max -; display to arrival ms p50 - p95 - max -; conversion ms p50 - p95 - max -")
    }

    func testPercentilesAreNearestRank() {
        // 20 values 1...20 ms: p50 is the 10th, p95 the 19th.
        var stats = ScreencastFrameTimingStats()
        for i in 1 ... 20 {
            stats.conversionCompleted(duration: Double(i) / 1000.0)
        }
        XCTAssertTrue(stats.takeSummary().hasSuffix("conversion ms p50 10.0 p95 19.0 max 20.0"))
    }

    func testMachAbsoluteTimeIsConvertedToSeconds() {
        // 24 MHz ticks (timebase 125/3): 24 million ticks are one second.
        XCTAssertEqual(ScreencastFrameTimingStats.seconds(machAbsoluteTime: 24_000_000, numer: 125, denom: 3), 1.0, accuracy: 0.000001)
        XCTAssertEqual(ScreencastFrameTimingStats.seconds(machAbsoluteTime: 1_000_000_000, numer: 1, denom: 1), 1.0, accuracy: 0.000001)
    }
}
