import XCTest
@testable import Display

/// What else runs during a logged chat-list scroll (#241): how late the main thread serves the display link, how long
/// each scroll update's work takes, which frame-rate ranges are asked for, and which fixed-rate timers run.
final class FrameRateActivityTests: XCTestCase {
    func test_intervalsNameTheLateCallbacksAndTheWork() {
        var summary = ScrollFrameIntervals(nominalFrameDuration: 1.0 / 120.0)
        // How far past its frame's target time a link callback ran: past it, the frame is missed.
        summary.addCallbackLateness(-0.006)
        summary.addCallbackLateness(0.002)
        summary.addCallbackLateness(-0.001)
        summary.addWork(0.002)
        summary.addWork(0.009)
        summary.addWork(0.005)
        // The main-thread apply of rows laid out off the main thread, which the scroll update itself only queues.
        summary.addApply(0.012)
        summary.addApply(0.001)
        XCTAssertEqual(summary.description, "intervals=0 nominal=8.3ms late median=-1.0ms max=2.0ms >0ms=1 didScroll work max=9.0ms >4ms=2 apply max=12.0ms >4ms=1")
    }

    func test_callbacksThatAreAllEarlyNameHowCloseTheyCame() {
        var summary = ScrollFrameIntervals(nominalFrameDuration: 1.0 / 120.0)
        summary.addCallbackLateness(-0.006)
        summary.addCallbackLateness(-0.002)
        XCTAssertEqual(summary.description, "intervals=0 nominal=8.3ms late median=-2.0ms max=-2.0ms >0ms=0")
    }

    func test_rangeRequestsAreTalliedBySourceAndRange() {
        var tally = FrameRateRequestTally()
        XCTAssertEqual(tally.description, "none")
        tally.note(source: "CAAnimation", minimum: 30.0, maximum: 120.0, preferred: 120.0)
        tally.note(source: "NavigationKeyframes", minimum: 80.0, maximum: 120.0, preferred: 0.0)
        tally.note(source: "CAAnimation", minimum: 30.0, maximum: 120.0, preferred: 120.0)
        XCTAssertEqual(tally.description, "CAAnimation 30-120/120 x2, NavigationKeyframes 80-120/0 x1")
    }

    func test_runningTimersAreCountedUntilTheyStop() {
        var timers = FrameRateTimers()
        XCTAssertEqual(timers.description, "none")
        timers.update(name: "DCTMultiAnimationRenderer 60 Hz", isRunning: true)
        timers.update(name: "DCTMultiAnimationRenderer 60 Hz", isRunning: true)
        XCTAssertEqual(timers.description, "DCTMultiAnimationRenderer 60 Hz x2")
        timers.update(name: "DCTMultiAnimationRenderer 60 Hz", isRunning: false)
        timers.update(name: "DCTMultiAnimationRenderer 60 Hz", isRunning: false)
        XCTAssertEqual(timers.description, "none")
    }
}
