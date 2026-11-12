import XCTest
@testable import Display

/// `ScrollFrameIntervals` sums up one scroll's frame intervals for the app's log (#241, chat list stutter on iPhone
/// Duo): how many were one, two, three or more nominal frames long, and how many were shorter than one, which is what a
/// panel running faster than its screen reports shows.
final class ScrollFrameIntervalsTests: XCTestCase {
    private func intervals(nominal: Double, steps: [Double]) -> ScrollFrameIntervals {
        var result = ScrollFrameIntervals(nominalFrameDuration: nominal)
        var timestamp = 100.0
        result.add(timestamp: timestamp)
        for step in steps {
            timestamp += step
            result.add(timestamp: timestamp)
        }
        return result
    }

    func test_countsIntervalsInWholeNominalFrames() {
        let frame = 1.0 / 120.0
        let summary = self.intervals(nominal: frame, steps: [frame, frame, frame * 2.0, frame, frame * 3.0, frame * 5.0])
        XCTAssertEqual(summary.count, 6)
        XCTAssertEqual(summary.shorterThanOneFrame, 0)
        XCTAssertEqual(summary.frames, [3, 1, 1, 1])
    }

    func test_intervalsShorterThanTheNominalFrameAreCountedApart() {
        // The screen reports 60 Hz while the scroll runs at 120 Hz.
        let summary = self.intervals(nominal: 1.0 / 60.0, steps: [1.0 / 120.0, 1.0 / 120.0, 1.0 / 60.0])
        XCTAssertEqual(summary.shorterThanOneFrame, 2)
        XCTAssertEqual(summary.frames, [1, 0, 0, 0])
    }

    func test_descriptionNamesTheBucketsMedianAndMaximum() {
        let frame = 1.0 / 120.0
        let summary = self.intervals(nominal: frame, steps: [frame, frame, frame * 3.0])
        XCTAssertEqual(summary.description, "intervals=3 nominal=8.3ms <1x=0 1x=2 2x=0 3x=1 4x+=0 median=8.3ms max=25.0ms")
    }

    func test_descriptionNamesTheGrantedFrameDurations() {
        let frame = 1.0 / 120.0
        var summary = ScrollFrameIntervals(nominalFrameDuration: frame)
        summary.add(timestamp: 1.0, frameDuration: frame)
        summary.add(timestamp: 1.0 + frame, frameDuration: frame)
        summary.add(timestamp: 1.0 + frame * 3.0, frameDuration: frame * 2.0)
        XCTAssertEqual(summary.description, "intervals=2 nominal=8.3ms <1x=0 1x=1 2x=1 3x=0 4x+=0 median=16.7ms max=16.7ms granted=8.3-16.7ms")
    }

    func test_descriptionCountsTheScrollsOwnUpdatesBesideTheLinksFrames() {
        // The scroll updated at half the rate of the link it is timed by.
        let frame = 1.0 / 120.0
        var summary = ScrollFrameIntervals(nominalFrameDuration: frame)
        for i in 0 ..< 5 {
            summary.add(timestamp: 1.0 + frame * Double(i), frameDuration: frame)
            if i % 2 == 0 {
                summary.addScrollUpdate()
            }
        }
        XCTAssertEqual(summary.description, "intervals=4 nominal=8.3ms <1x=0 1x=4 2x=0 3x=0 4x+=0 median=8.3ms max=8.3ms granted=8.3-8.3ms scroll updates=3")
    }

    func test_theMaximumCountsIntervalsPastTheStoredOnes() {
        let frame = 1.0 / 120.0
        let summary = self.intervals(nominal: frame, steps: Array(repeating: frame, count: 5000) + [frame * 10.0])
        XCTAssertEqual(summary.count, 5001)
        XCTAssertTrue(summary.description.hasSuffix("max=83.3ms"), summary.description)
    }

    func test_aFirstTimestampAloneHasNoIntervals() {
        let summary = self.intervals(nominal: 1.0 / 120.0, steps: [])
        XCTAssertEqual(summary.count, 0)
        XCTAssertEqual(summary.description, "intervals=0 nominal=8.3ms")
    }
}
