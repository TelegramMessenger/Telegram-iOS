import XCTest
@testable import DualRoundVideoModel

/// What playback draws when the output has no frame for the time drawn, and whose time's layout goes with the frame.
final class DualRoundVideoShownFrameTests: XCTestCase {
    func testNothingBeforeTheFirstFrame() {
        var shown = DualRoundVideoShownFrame<String>()
        XCTAssertNil(shown.resolve(clock: 0.1, fresh: nil))
    }

    func testFreshFrameIsDrawnWithTheClocksLayout() {
        var shown = DualRoundVideoShownFrame<String>()
        let resolved = shown.resolve(clock: 1.02, fresh: (frame: "a", time: 1.0))
        XCTAssertEqual(resolved?.frame, "a")
        XCTAssertEqual(resolved?.time, 1.0)
        XCTAssertEqual(resolved?.layoutTime, 1.02)
    }

    func testLastFrameStaysThroughTheWrap() {
        var shown = DualRoundVideoShownFrame<String>()
        _ = shown.resolve(clock: 15.79, fresh: (frame: "last", time: 15.77))
        // The clock is back at the start and the output has nothing yet: the last frame, with its own time's layout.
        let resolved = shown.resolve(clock: 0.02, fresh: nil)
        XCTAssertEqual(resolved?.frame, "last")
        XCTAssertEqual(resolved?.time, 15.77)
        XCTAssertEqual(resolved?.layoutTime, 15.77)
        // The new pass's first frame takes over.
        let next = shown.resolve(clock: 0.05, fresh: (frame: "first", time: 0.0))
        XCTAssertEqual(next?.frame, "first")
        XCTAssertEqual(next?.layoutTime, 0.05)
    }

    func testShortGapKeepsTheClocksLayout() {
        var shown = DualRoundVideoShownFrame<String>()
        _ = shown.resolve(clock: 1.0, fresh: (frame: "a", time: 1.0))
        let resolved = shown.resolve(clock: 1.05, fresh: nil)
        XCTAssertEqual(resolved?.frame, "a")
        XCTAssertEqual(resolved?.layoutTime, 1.05)
    }

    func testFrameOfAnotherTimeKeepsItsOwnLayout() {
        var shown = DualRoundVideoShownFrame<String>()
        // A stall: the clock runs on, the frame stays behind.
        XCTAssertEqual(shown.resolve(clock: 5.3, fresh: (frame: "a", time: 5.0))?.layoutTime, 5.0)
        // A seek's start: the clock is at the target before its frame.
        XCTAssertEqual(shown.resolve(clock: 1.0, fresh: (frame: "a", time: 5.0))?.layoutTime, 5.0)
        // The bound itself still counts as the clock's.
        XCTAssertEqual(shown.resolve(clock: 5.1, fresh: (frame: "b", time: 5.0))?.layoutTime, 5.1)
    }

    func testResetShowsThePreviewAgain() {
        var shown = DualRoundVideoShownFrame<String>()
        _ = shown.resolve(clock: 1.0, fresh: (frame: "a", time: 1.0))
        shown.reset()
        XCTAssertNil(shown.resolve(clock: 1.1, fresh: nil))
    }
}
