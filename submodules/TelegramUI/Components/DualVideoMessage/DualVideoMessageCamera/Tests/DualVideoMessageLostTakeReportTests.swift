import XCTest
@testable import DualVideoMessageCamera

/// The chat is told a take was lost once a take, and says whether an earlier part survives. The controller holds a
/// `DualVideoMessageLostTakeReporter`, starts it at each take and tells the host what it returns.
final class DualVideoMessageLostTakeReportTests: XCTestCase {
    func testWriterFailureThenLostStopReportsOnce() {
        var reporter = DualVideoMessageLostTakeReporter()
        XCTAssertEqual(reporter.writerFailed(earlierPartKept: false), .lost)
        // The stop it causes finds the file failed as well.
        XCTAssertNil(reporter.stopped(outcome: .lost, earlierPartKept: false))
    }

    func testWriterFailureThenLostStopWithAnEarlierPartReportsPartKeptOnce() {
        var reporter = DualVideoMessageLostTakeReporter()
        XCTAssertEqual(reporter.writerFailed(earlierPartKept: true), .partKept)
        XCTAssertNil(reporter.stopped(outcome: .lost, earlierPartKept: true))
    }

    func testLostStopAloneReportsTheKindOfWhatSurvives() {
        var alone = DualVideoMessageLostTakeReporter()
        XCTAssertEqual(alone.stopped(outcome: .lost, earlierPartKept: false), .lost)
        var withEarlier = DualVideoMessageLostTakeReporter()
        XCTAssertEqual(withEarlier.stopped(outcome: .lost, earlierPartKept: true), .partKept)
    }

    func testContinuingToRecordResetsTheOnce() {
        var reporter = DualVideoMessageLostTakeReporter()
        XCTAssertEqual(reporter.stopped(outcome: .lost, earlierPartKept: false), .lost)
        XCTAssertNil(reporter.writerFailed(earlierPartKept: false))
        // Recording on after the stop starts a take.
        reporter.startTake()
        XCTAssertEqual(reporter.writerFailed(earlierPartKept: true), .partKept)
        XCTAssertNil(reporter.joinFailed())
    }

    func testJoinFailureAfterACleanPartReportsOnceAsPartKept() {
        var reporter = DualVideoMessageLostTakeReporter()
        // The stop of the part recorded on was clean: nothing reported.
        XCTAssertNil(reporter.stopped(outcome: .kept, earlierPartKept: true))
        XCTAssertEqual(reporter.joinFailed(), .partKept)
        XCTAssertNil(reporter.joinFailed())
    }

    func testDiscardedAndKeptReportNothingAndSpendNothing() {
        for earlier in [false, true] {
            var reporter = DualVideoMessageLostTakeReporter()
            XCTAssertNil(reporter.stopped(outcome: .discarded, earlierPartKept: earlier))
            XCTAssertNil(reporter.stopped(outcome: .kept, earlierPartKept: earlier))
            // (A later failure of the same take still reports.)
            XCTAssertNotNil(reporter.writerFailed(earlierPartKept: earlier))
        }
    }
}
