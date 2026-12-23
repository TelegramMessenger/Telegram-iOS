import Foundation
import XCTest
import CallScreen

/// Pins when a 1:1 call's video is shown as paused (its last frame blurred, "Video is paused" over it): from the moment
/// the other party reports it paused until the first frame after it resumes, so the stale last frame never shows sharp
/// in between.
final class PrivateCallVideoPauseStateTests: XCTestCase {
    func testNotPausedInitially() {
        let state = PrivateCallVideoPauseState()
        XCTAssertFalse(state.isDisplayedAsPaused)
    }

    func testShownAsPausedAsSoonAsPaused() {
        var state = PrivateCallVideoPauseState()
        state.update(isPaused: true)
        XCTAssertTrue(state.isDisplayedAsPaused)
    }

    /// A frame arriving while paused (one already in flight) does not lift it.
    func testFrameWhilePausedKeepsItPaused() {
        var state = PrivateCallVideoPauseState()
        state.update(isPaused: true)
        state.frameReceived()
        XCTAssertTrue(state.isDisplayedAsPaused)
    }

    /// Resuming keeps the frozen frame blurred until a new frame arrives.
    func testResumedStaysPausedUntilTheNextFrame() {
        var state = PrivateCallVideoPauseState()
        state.update(isPaused: true)
        state.update(isPaused: false)
        XCTAssertTrue(state.isDisplayedAsPaused)
        state.update(isPaused: false)
        XCTAssertTrue(state.isDisplayedAsPaused)
        state.frameReceived()
        XCTAssertFalse(state.isDisplayedAsPaused)
    }

    func testFramesWithoutAPauseChangeNothing() {
        var state = PrivateCallVideoPauseState()
        state.update(isPaused: false)
        state.frameReceived()
        XCTAssertFalse(state.isDisplayedAsPaused)
    }

    func testPausingAgainBeforeTheNextFrameStaysPaused() {
        var state = PrivateCallVideoPauseState()
        state.update(isPaused: true)
        state.update(isPaused: false)
        state.update(isPaused: true)
        state.frameReceived()
        XCTAssertTrue(state.isDisplayedAsPaused)
    }
}
