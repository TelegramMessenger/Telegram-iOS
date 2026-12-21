import XCTest
@testable import DualVideoMessageCamera

/// A video message is at least a second long: a take let go or stopped before that goes back into the button.
final class DualVideoMessageStopOutcomeTests: XCTestCase {
    func testAMessageIsAtLeastOneSecond() {
        XCTAssertFalse(DualVideoMessageStopOutcome.isLongEnough(0.9))
        XCTAssertTrue(DualVideoMessageStopOutcome.isLongEnough(1.0))
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 0.9, earlierPartKept: false), .discarded)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 0.9, earlierPartKept: false), .discarded, "let go too soon: nothing is said to be lost")
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 1.0, earlierPartKept: false), .kept)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 1.0, earlierPartKept: false), .lost)
    }

    /// Recorded on after "continue recording": the message has its second already, so a part is kept unless it was
    /// stopped at once.
    func testAPartRecordedOnNeedsNoSecondOfItsOwn() {
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 0.5, earlierPartKept: true), .kept)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 0.5, earlierPartKept: true), .lost)
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: true, duration: 0.2, earlierPartKept: true), .discarded, "stopped at once")
        XCTAssertEqual(DualVideoMessageStopOutcome.of(fileWritten: false, duration: 0.2, earlierPartKept: true), .discarded, "stopped at once")
    }
}
