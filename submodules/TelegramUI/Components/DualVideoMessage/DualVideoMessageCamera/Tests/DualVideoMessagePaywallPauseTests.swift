import XCTest
@testable import DualVideoMessageCamera

/// The recording under the paywall: paused as soon as there is something to keep, ended only by the paywall's closing.
final class DualVideoMessagePaywallPauseTests: XCTestCase {
    func testPausesAtOnce() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
    }

    func testPausesAtOnceAfterAnEarlierPart() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: true)
        XCTAssertEqual(pause.opened(recorded: 0.0), .pause)
    }

    func testWaitsForSomethingToKeep() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        XCTAssertNil(pause.durationUpdated(0.9))
        XCTAssertEqual(pause.durationUpdated(1.0), .pause)
        XCTAssertNil(pause.durationUpdated(1.1))
    }

    func testClosedBeforeThePause() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        XCTAssertEqual(pause.closed(), .end(.keepRecording))
        XCTAssertNil(pause.durationUpdated(0.5), "closed: it records on")
    }

    func testClosedAfterThePause() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
        XCTAssertNil(pause.pauseFinished(.kept))
        XCTAssertEqual(pause.closed(), .end(.preview))
    }

    func testClosedWhileTheFileIsFinishing() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
        XCTAssertNil(pause.closed())
        XCTAssertEqual(pause.pauseFinished(.kept), .end(.preview))
    }

    func testLostPart() {
        for earlierPartKept in [false, true] {
            var pause = DualVideoMessagePaywallPause(earlierPartKept: earlierPartKept)
            XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
            XCTAssertNil(pause.pauseFinished(.lost))
            XCTAssertEqual(pause.closed(), .end(earlierPartKept ? .preview : .back))
        }
    }

    func testInterruptedBeforeAnythingWasRecorded() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        pause.interrupted()
        XCTAssertEqual(pause.closed(), .end(.back))
    }

    func testInterruptedAfterThePause() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
        XCTAssertNil(pause.pauseFinished(.kept))
        pause.interrupted()
        XCTAssertEqual(pause.closed(), .end(.preview))
    }

    func testWriterFailedBeforeThePause() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        pause.writerFailed()
        XCTAssertNil(pause.durationUpdated(0.4))
        XCTAssertEqual(pause.closed(), .end(.back))
    }

    func testTappedRightAfterGoingOn() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: true)
        XCTAssertEqual(pause.opened(recorded: 0.0), .pause)
        XCTAssertNil(pause.pauseFinished(.discarded))
        XCTAssertEqual(pause.closed(), .end(.preview))
    }

    func testClosesOnce() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(pause.opened(recorded: 2.0), .pause)
        XCTAssertNil(pause.pauseFinished(.kept))
        XCTAssertEqual(pause.closed(), .end(.preview))
        XCTAssertNil(pause.closed())
    }

    /// Review: a lock tapped after a closing that came while the pause was still finishing opened a second paywall, whose
    /// end could show or delete the part the first one's finish was still writing.
    func testNoSecondPaywallWhileThePauseIsFinishing() {
        XCTAssertTrue(DualVideoMessagePaywallPause.offersPaywall(isPaywallUp: false, isPaused: false, isRecording: true))
        XCTAssertFalse(DualVideoMessagePaywallPause.offersPaywall(isPaywallUp: false, isPaused: true, isRecording: true))
        XCTAssertFalse(DualVideoMessagePaywallPause.offersPaywall(isPaywallUp: true, isPaused: false, isRecording: true))
        XCTAssertFalse(DualVideoMessagePaywallPause.offersPaywall(isPaywallUp: false, isPaused: false, isRecording: false))
    }

    /// Review: closed before the pause took, the recording goes on while the paywall is still going. A camera taken away
    /// or a writer failing then was refused and forgotten; it ends the recording once the paywall has gone, as `.back`
    /// waits for it too.
    func testCameraTakenAwayWhileGoingEndsTheRecordingOnceGone() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        XCTAssertEqual(pause.closed(), .end(.keepRecording))
        pause.interrupted()
        XCTAssertEqual(pause.gone(), .cameraInterrupted)
    }

    func testWriterFailingWhileGoingEndsTheRecordingOnceGone() {
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: 0.1))
        XCTAssertEqual(pause.closed(), .end(.keepRecording))
        pause.writerFailed()
        XCTAssertEqual(pause.gone(), .writerFailed)
    }

    func testNothingEndsOnceGoneWhenNothingFailedWhileGoing() {
        var goingOn = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(goingOn.opened(recorded: 0.1))
        XCTAssertEqual(goingOn.closed(), .end(.keepRecording))
        XCTAssertNil(goingOn.gone())

        // Broken under the paywall: its end said so already.
        var broken = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(broken.opened(recorded: 0.1))
        broken.interrupted()
        XCTAssertEqual(broken.closed(), .end(.back))
        XCTAssertNil(broken.gone())

        // Paused: its part is in its file and the closing stopped it.
        var paused = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertEqual(paused.opened(recorded: 2.0), .pause)
        XCTAssertNil(paused.pauseFinished(.kept))
        XCTAssertEqual(paused.closed(), .end(.preview))
        paused.interrupted()
        XCTAssertNil(paused.gone())
    }

    /// Review: the pause once took at the minimum exactly, which a stop did not keep — closing then went back into the
    /// button. The pause and the stop go by the same line.
    func testPausesOnlyWhenAStopWouldKeepThePart() {
        let least = DualVideoMessageStopOutcome.minimumDuration
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: least - 0.01, earlierPartKept: false), .discarded)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: least, earlierPartKept: false), .kept)
        var pause = DualVideoMessagePaywallPause(earlierPartKept: false)
        XCTAssertNil(pause.opened(recorded: least - 0.01))
        XCTAssertEqual(pause.durationUpdated(least), .pause)
    }
}
