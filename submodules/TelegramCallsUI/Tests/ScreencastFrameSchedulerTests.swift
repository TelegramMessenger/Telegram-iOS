import Foundation
import XCTest
@testable import TelegramCallsUI

/// Pins how captured frames are scheduled around the pacer: a steady 60 from a 120 Hz display with the
/// periodic tick running, a frame held back (by the rate limit or a busy capturer) sent only once the
/// stream has gone quiet, so no stale frame lands between fresh ones; and the capture size the
/// capturer can take without a per-frame crop.
final class ScreencastFrameSchedulerTests: XCTestCase {
    private enum Event {
        case frame(Double)
        case tick(Double)

        var time: Double {
            switch self {
            case let .frame(time), let .tick(time):
                return time
            }
        }
    }

    /// Runs frames at `rate` for `duration` with a tick every 0.1 s; a sent frame keeps the capturer
    /// busy for `conversionTime`. Returns the send times.
    private func simulate(rate: Double, duration: Double, conversionTime: Double) -> [Double] {
        var events: [Event] = []
        var index = 0
        while Double(index) / rate < duration {
            events.append(.frame(Double(index) / rate))
            index += 1
        }
        var tick = 0.013
        while tick < duration {
            events.append(.tick(tick))
            tick += 0.1
        }
        events.sort(by: { $0.time < $1.time })

        var scheduler = ScreencastFrameScheduler()
        var busyUntil = -1.0
        var sends: [Double] = []
        for event in events {
            let inFlight = event.time < busyUntil
            switch event {
            case let .frame(time):
                if scheduler.frameArrived(at: time, isPreviousFrameInFlight: inFlight) == .send {
                    sends.append(time)
                    busyUntil = time + conversionTime
                }
            case let .tick(time):
                switch scheduler.tick(at: time, isPreviousFrameInFlight: inFlight) {
                case .none:
                    break
                case .sendLatest, .repeatLatest:
                    sends.append(time)
                    busyUntil = time + conversionTime
                }
            }
        }
        return sends
    }

    func test120HzWithTicksSendsAnEven60() {
        let sends = simulate(rate: 120.0, duration: 1.0, conversionTime: 0.005)
        XCTAssertEqual(sends.count, 60)
        for i in 1 ..< sends.count {
            XCTAssertEqual(sends[i] - sends[i - 1], 1.0 / 60.0, accuracy: 0.0001, "send \(i) breaks the cadence")
        }
    }

    func test120HzWithASlowCapturerStaysEven() {
        // Conversion slower than a 120 Hz period but faster than 60 Hz must still give an even 60.
        let sends = simulate(rate: 120.0, duration: 1.0, conversionTime: 0.014)
        XCTAssertEqual(sends.count, 60)
        for i in 1 ..< sends.count {
            XCTAssertEqual(sends[i] - sends[i - 1], 1.0 / 60.0, accuracy: 0.0001, "send \(i) breaks the cadence")
        }
    }

    func testHeldBackFinalFrameGoesOutOnceTheStreamIsQuiet() {
        var scheduler = ScreencastFrameScheduler()
        XCTAssertEqual(scheduler.frameArrived(at: 0.0, isPreviousFrameInFlight: false), .send)
        XCTAssertEqual(scheduler.frameArrived(at: 0.005, isPreviousFrameInFlight: false), .heldBackTooSoon)
        XCTAssertEqual(scheduler.tick(at: 0.03, isPreviousFrameInFlight: false), .none)
        XCTAssertEqual(scheduler.tick(at: 0.06, isPreviousFrameInFlight: false), .sendLatest)
        XCTAssertEqual(scheduler.tick(at: 0.2, isPreviousFrameInFlight: false), .none)
        XCTAssertEqual(scheduler.tick(at: 0.56, isPreviousFrameInFlight: false), .repeatLatest)
    }

    func testFrameHeldBackByABusyCapturerWaitsForIt() {
        var scheduler = ScreencastFrameScheduler()
        XCTAssertEqual(scheduler.frameArrived(at: 0.0, isPreviousFrameInFlight: false), .send)
        XCTAssertEqual(scheduler.frameArrived(at: 0.02, isPreviousFrameInFlight: true), .heldBackInFlight)
        XCTAssertEqual(scheduler.tick(at: 0.1, isPreviousFrameInFlight: true), .none)
        XCTAssertEqual(scheduler.tick(at: 0.2, isPreviousFrameInFlight: false), .sendLatest)
    }

    func testABusyCapturerIsTheReasonEvenWhenTheFrameIsAlsoTooSoon() {
        var scheduler = ScreencastFrameScheduler()
        XCTAssertEqual(scheduler.frameArrived(at: 0.0, isPreviousFrameInFlight: false), .send)
        XCTAssertEqual(scheduler.frameArrived(at: 0.004, isPreviousFrameInFlight: true), .heldBackInFlight)
        XCTAssertEqual(scheduler.frameArrived(at: 0.008, isPreviousFrameInFlight: false), .heldBackTooSoon)
        XCTAssertEqual(scheduler.frameArrived(at: 0.0125, isPreviousFrameInFlight: false), .send)
    }

    func testNothingBeforeTheFirstFrame() {
        var scheduler = ScreencastFrameScheduler()
        XCTAssertEqual(scheduler.tick(at: 10.0, isPreviousFrameInFlight: false), .none)
    }

    private func encodedSize(_ width: Int, _ height: Int) -> [Int] {
        let size = ScreencastCaptureSize.encodedSize(width: width, height: height)
        return [size.width, size.height]
    }

    func testFramesAreBroughtDownToOneMegapixel() {
        // An unfolded iPhone Duo (2007x2853, 5.7 Mpx), the folded one (1396x2032), a Pro Max.
        XCTAssertEqual(encodedSize(2007, 2853), [836, 1192])
        XCTAssertEqual(encodedSize(1396, 2032), [828, 1204])
        XCTAssertEqual(encodedSize(1290, 2796), [676, 1472])
        // Landscape is the same, sideways.
        XCTAssertEqual(encodedSize(2853, 2007), [1192, 836])
        for size in [encodedSize(2007, 2853), encodedSize(1396, 2032), encodedSize(1206, 2622)] {
            XCTAssertLessThanOrEqual(size[0] * size[1], 1_000_000)
            XCTAssertEqual(size[0] % 4, 0)
            XCTAssertEqual(size[1] % 4, 0)
        }
    }

    func testSmallFramesAreOnlyRoundedToAMultipleOfFour() {
        // The capturer crops and rescales on the CPU any frame whose sides are not multiples of 4.
        XCTAssertEqual(encodedSize(800, 600), [800, 600])
        XCTAssertEqual(encodedSize(1001, 999), [1000, 996])
        XCTAssertEqual(encodedSize(2, 2), [4, 4])
    }
}

/// Pins `ScreencastFrameInFlight`: the frame the capturer is converting holds the next one back until
/// its completion, or for at most a second; only the latest frame's completion clears it.
final class ScreencastFrameInFlightTests: XCTestCase {
    func testAFrameIsInFlightUntilItCompletes() {
        var inFlight = ScreencastFrameInFlight(maxDuration: 1.0)
        XCTAssertFalse(inFlight.isInFlight(at: 0.0))
        let generation = inFlight.sent(at: 0.0)
        XCTAssertTrue(inFlight.isInFlight(at: 0.5))
        inFlight.completed(generation: generation)
        XCTAssertFalse(inFlight.isInFlight(at: 0.5))
    }

    func testAFrameStuckLongerThanTheLimitNoLongerHoldsTheNextOneBack() {
        var inFlight = ScreencastFrameInFlight(maxDuration: 1.0)
        _ = inFlight.sent(at: 0.0)
        XCTAssertTrue(inFlight.isInFlight(at: 0.99))
        XCTAssertFalse(inFlight.isInFlight(at: 1.0))
    }

    func testALateCompletionOfAnOlderFrameKeepsTheNewerOneInFlight() {
        // A media-thread stall: the first frame's completion arrives after the next frame went out.
        var inFlight = ScreencastFrameInFlight(maxDuration: 1.0)
        let first = inFlight.sent(at: 0.0)
        XCTAssertFalse(inFlight.isInFlight(at: 1.1))
        let second = inFlight.sent(at: 1.1)

        inFlight.completed(generation: first)
        XCTAssertTrue(inFlight.isInFlight(at: 1.15))

        inFlight.completed(generation: second)
        XCTAssertFalse(inFlight.isInFlight(at: 1.15))
    }

    func testResetClearsTheFrameInFlight() {
        var inFlight = ScreencastFrameInFlight(maxDuration: 1.0)
        let generation = inFlight.sent(at: 0.0)
        inFlight.reset()
        XCTAssertFalse(inFlight.isInFlight(at: 0.1))
        inFlight.completed(generation: generation)
        XCTAssertFalse(inFlight.isInFlight(at: 0.1))
    }
}
