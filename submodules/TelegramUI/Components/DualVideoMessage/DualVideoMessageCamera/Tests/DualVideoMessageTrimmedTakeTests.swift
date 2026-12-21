import XCTest
import DualVideoMessageCamera

/// A trimmed message never goes as the whole recording: a failed cut is tried again, and then nothing goes.
final class DualVideoMessageTrimmedTakeTests: XCTestCase {
    private let kept: ClosedRange<Double> = 2.0 ... 6.0

    func testUntrimmedIsTheWhole() {
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: nil, cutRange: nil, cutIsDone: false, cutSucceeded: false, failedCuts: 0), .whole)
        // Back to the whole after a cut: the whole, whatever the cut did.
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: nil, cutRange: self.kept, cutIsDone: true, cutSucceeded: false, failedCuts: 3), .whole)
    }

    func testWaitsForTheCut() {
        // Not started, started for another part, or under way.
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: nil, cutIsDone: false, cutSucceeded: false, failedCuts: 0), .cutFirst)
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: 1.0 ... 6.0, cutIsDone: true, cutSucceeded: true, failedCuts: 0), .cutFirst)
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: self.kept, cutIsDone: false, cutSucceeded: false, failedCuts: 0), .cutFirst)
    }

    func testCutPartGoes() {
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: self.kept, cutIsDone: true, cutSucceeded: true, failedCuts: 0), .trimmed)
    }

    func testFailedCutIsRetriedThenNothingGoes() {
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: self.kept, cutIsDone: true, cutSucceeded: false, failedCuts: 1), .retryCut)
        XCTAssertEqual(DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: self.kept, cutIsDone: true, cutSucceeded: false, failedCuts: 2), .failed)
    }

    func testTrimmedNeverResolvesToTheWhole() {
        for cutRange in [nil, self.kept, 0.0 ... 1.0] as [ClosedRange<Double>?] {
            for cutIsDone in [false, true] {
                for cutSucceeded in [false, true] {
                    for failedCuts in 0 ... 4 {
                        let take = DualVideoMessageTrimmedTake.resolve(trimRange: self.kept, cutRange: cutRange, cutIsDone: cutIsDone, cutSucceeded: cutSucceeded, failedCuts: failedCuts)
                        XCTAssertNotEqual(take, .whole)
                        if take == .trimmed {
                            XCTAssertTrue(cutSucceeded && cutIsDone && cutRange == self.kept)
                        }
                    }
                }
            }
        }
    }
}
