import XCTest
import DualRoundVideoModel
@testable import DualVideoMessageCamera

final class DualRoundVideoRecordingStatsTests: XCTestCase {
    func testFramesAndDropsAreCountedPerCamera() {
        let stats = DualRoundVideoRecordingStats(at: 100.0)
        for _ in 0 ..< 58 {
            stats.delivered(.front, age: 0.010)
        }
        stats.delivered(.back, age: 0.050)
        stats.dropped(.front, reason: "FrameWasLate")
        stats.dropped(.front, reason: "FrameWasLate")
        stats.dropped(.front, reason: "OutOfBuffers")
        let text = stats.summary(at: 102.0)
        XCTAssertTrue(text.contains("front 29.0 fps dropped 2 FrameWasLate 1 OutOfBuffers"), text)
        XCTAssertTrue(text.contains("back 0.5 fps;"), text)
        XCTAssertTrue(text.contains("age 10.7/50"), text)
    }

    func testTimingKeepsAverageAndWorst() {
        var timing = DualRoundVideoRecordingStats.Timing()
        timing.add(0.002)
        timing.add(0.004)
        timing.add(0.030)
        XCTAssertEqual(timing.text, "12.0/30")
        XCTAssertEqual(timing.count, 3)
    }

    func testOpeningKeepsTheFirstMoments() {
        let stats = DualRoundVideoRecordingStats(at: 10.0)
        // (Before the opening: nothing to count from.)
        stats.reached(.previewFrame, at: 10.0)
        stats.opened(at: 10.0)
        stats.reached(.frontFrame, at: 10.4)
        stats.reached(.frontFrame, at: 10.9)
        stats.reached(.writtenFrame, at: 11.25)
        XCTAssertTrue(stats.summary(at: 12.0).hasSuffix("since opening, s: front camera 0.40, file 1.25"), stats.summary(at: 12.0))
    }

    func testAPausedPreviewIsNotALateRefresh() {
        let stats = DualRoundVideoRecordingStats(at: 0.0)
        stats.refreshed(at: 1.000)
        stats.refreshed(at: 1.016)
        stats.refreshed(at: 1.050)
        stats.refreshesPaused()
        stats.refreshed(at: 9.000)
        stats.refreshed(at: 9.017)
        XCTAssertTrue(stats.summary(at: 10.0).contains("longest refresh 34 ms"), stats.summary(at: 10.0))
    }

    func testAPartStartsFromNothing() {
        let stats = DualRoundVideoRecordingStats(at: 0.0)
        stats.opened(at: 0.0)
        stats.reached(.writtenFrame, at: 0.5)
        stats.delivered(.front, age: 0.010)
        stats.dropped(.front, reason: "FrameWasLate")
        stats.add(.sides, 0.020)
        stats.beginPart(at: 5.0)
        stats.delivered(.back, age: 0.010)
        let text = stats.summary(at: 6.0)
        XCTAssertFalse(text.contains("FrameWasLate"), text)
        XCTAssertFalse(text.contains("file picture"), text)
        XCTAssertTrue(text.contains("back 1.0 fps"), text)
        // (The opening is the screen's, not the part's.)
        XCTAssertTrue(text.contains("file 0.50"), text)
    }
}
