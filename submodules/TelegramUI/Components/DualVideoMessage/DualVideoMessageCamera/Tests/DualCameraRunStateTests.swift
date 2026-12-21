import XCTest
@testable import DualVideoMessageCamera

/// The camera must not come on after the screen asked it off: a stop that lands before the microphone's activation
/// completes (a press under a second; "continue recording" and Stop at once) cancels the session's start, and so does
/// a start that has since been superseded by a later one.
final class DualCameraRunStateTests: XCTestCase {
    func testStartedAndNotStoppedStarts() {
        var state = DualCameraRunState()
        let generation = state.start()
        XCTAssertTrue(state.shouldStartSession(generation: generation))
    }

    func testNeverStartedDoesNotStart() {
        XCTAssertFalse(DualCameraRunState().shouldStartSession(generation: 0))
    }

    func testStopBeforeTheActivationCompletesCancelsTheStart() {
        var state = DualCameraRunState()
        let generation = state.start()
        state.stop()
        XCTAssertFalse(state.shouldStartSession(generation: generation))
    }

    func testStartStopStartOnlyTheLatestCompletionStarts() {
        var state = DualCameraRunState()
        let first = state.start()
        state.stop()
        let second = state.start()
        XCTAssertFalse(state.shouldStartSession(generation: first))
        XCTAssertTrue(state.shouldStartSession(generation: second))
    }
}
