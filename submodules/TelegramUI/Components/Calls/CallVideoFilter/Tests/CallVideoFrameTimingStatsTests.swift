import XCTest
@testable import CallVideoFilter

/// The presented frames' timing a screen-share layer logs: skips and stamp jitter from the frames' RTP timestamps, the
/// app's presenting jitter from when each was drawn. The same measure as tgcalls' VideoFrameTimingStats at the sink.
final class CallVideoFrameTimingStatsTests: XCTestCase {
    private let ticks60: UInt32 = 1500
    private let seconds60: Double = 1.0 / 60.0

    /// Frames at 60 fps until the first report; `adjust(i)` returns extra (ticks, seconds) for the step after frame i.
    private func run(_ stats: inout CallVideoFrameTimingStats, rtp: UInt32 = 1000, time: Double = 100.0, maxFrames: Int = 400, adjust: (Int) -> (Int64, Double) = { _ in (0, 0.0) }) -> CallVideoFrameTimingStats.Report? {
        var rtp = rtp
        var time = time
        for i in 0 ..< maxFrames {
            if let report = stats.add(rtpTimestamp: rtp, at: time) {
                return report
            }
            let (extraTicks, extraSeconds) = adjust(i)
            rtp = rtp &+ UInt32(truncatingIfNeeded: Int64(self.ticks60) + extraTicks)
            time += self.seconds60 + extraSeconds
        }
        return nil
    }

    func testSteadyStreamReportsOneCleanWindow() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats))
        XCTAssertEqual(report.frames, 301)
        XCTAssertEqual(report.seconds, 5.0, accuracy: 0.02)
        XCTAssertEqual(report.mediaFps, 60.0, accuracy: 0.1)
        XCTAssertEqual(report.intervalMedianMs, 16.67, accuracy: 0.01)
        XCTAssertEqual(report.intervalsX1, 300)
        XCTAssertEqual(report.intervalsX2 + report.intervalsX3Plus + report.intervalsX0, 0)
        XCTAssertLessThan(report.offsetJitterMaxMs, 0.2)
    }

    func testSkippedFramesAreCountedAsMultiples() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats, adjust: { i in
            if i == 50 {
                return (Int64(self.ticks60), self.seconds60)
            } else if i == 100 {
                return (2 * Int64(self.ticks60), 2 * self.seconds60)
            }
            return (0, 0.0)
        }))
        XCTAssertEqual(report.intervalsX2, 1)
        XCTAssertEqual(report.intervalsX3Plus, 1)
        XCTAssertEqual(report.intervalMaxMs, 50.0, accuracy: 0.1)
        XCTAssertLessThan(report.offsetJitterMaxMs, 0.2)
    }

    func testPresentingJitterShowsInOffsetsOnly() throws {
        var stats = CallVideoFrameTimingStats()
        // Evenly stamped frames drawn 4 ms late every third frame.
        let report = try XCTUnwrap(self.run(&stats, adjust: { i in
            switch i % 3 {
            case 0:
                return (0, 0.004)
            case 1:
                return (0, -0.004)
            default:
                return (0, 0.0)
            }
        }))
        XCTAssertLessThan(report.intervalDeviationP95Ms, 0.01)
        XCTAssertEqual(report.offsetJitterP95Ms, 4.0, accuracy: 0.2)
    }

    func testStampJitterShowsInIntervals() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats, adjust: { i in
            switch i % 4 {
            case 0:
                return (270, 0.0)
            case 1:
                return (-270, 0.0)
            default:
                return (0, 0.0)
            }
        }))
        XCTAssertEqual(report.intervalsX1, 300)
        XCTAssertEqual(report.intervalDeviationP95Ms, 3.0, accuracy: 0.05)
    }

    func testRtpWrapIsNotAReset() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats, rtp: UInt32.max - 100 * self.ticks60))
        XCTAssertEqual(report.resets, 0)
        XCTAssertEqual(report.intervalsX1, 300)
    }

    func testStepBackStartsAfresh() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats, rtp: 900_000_000, maxFrames: 600, adjust: { i in
            return i == 30 ? (-800_000_000, 0.0) : (0, 0.0)
        }))
        XCTAssertEqual(report.resets, 1)
        XCTAssertEqual(report.intervalsX1, 300)
    }

    func testUnstampedFramesAreIgnored() {
        var stats = CallVideoFrameTimingStats()
        for i in 0 ..< 1000 {
            XCTAssertNil(stats.add(rtpTimestamp: 0, at: Double(i) * self.seconds60))
        }
    }

    func testDescriptionNamesTheBuckets() throws {
        var stats = CallVideoFrameTimingStats()
        let report = try XCTUnwrap(self.run(&stats))
        XCTAssertTrue(report.description.hasPrefix("301 frames in 5.00 s"), report.description)
        XCTAssertTrue(report.description.contains("x1 300 x2 0 x3+ 0"), report.description)
    }
}
