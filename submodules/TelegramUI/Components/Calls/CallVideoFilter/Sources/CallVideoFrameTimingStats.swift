import Foundation

/// The timing of the frames a video layer draws, summed up once per window (5 s): with tgcalls' `VideoFrameTimingStats`
/// at the engine's sink (the same measure and the same line), where a hitch in a screen share comes from.
///
/// - Media intervals: the steps between consecutive drawn frames' RTP timestamps, as multiples of their median. A frame
///   that reached the sink but was replaced before it was drawn shows here as x2 where the sink's line has none.
/// - Offset jitter: when each frame was drawn minus its media time, against the window's median. Above the sink's
///   arrival jitter, it is what the app's hops to the main thread and its drawing added.
///
/// A frame without a stamp (RTP timestamp 0) is ignored; a step back in media time, or one more than 2 s off the
/// drawing step (a new stream), starts afresh. Times are seconds on one clock.
public struct CallVideoFrameTimingStats {
    public struct Report: Equatable, CustomStringConvertible {
        public var frames: Int = 0
        public var seconds: Double = 0.0
        public var drawnFps: Double = 0.0
        public var mediaFps: Double = 0.0
        public var intervalMedianMs: Double = 0.0
        /// Intervals by round(interval / median): 0 (under half the median), 1, 2, 3 or more.
        public var intervalsX0: Int = 0
        public var intervalsX1: Int = 0
        public var intervalsX2: Int = 0
        public var intervalsX3Plus: Int = 0
        /// |interval - median| over the x1 intervals.
        public var intervalDeviationP95Ms: Double = 0.0
        public var intervalMaxMs: Double = 0.0
        /// |offset - median offset|.
        public var offsetJitterP50Ms: Double = 0.0
        public var offsetJitterP95Ms: Double = 0.0
        public var offsetJitterMaxMs: Double = 0.0
        public var resets: Int = 0

        public var description: String {
            return String(
                format: "%d frames in %.2f s (drawn %.1f fps, media %.1f fps); media interval median %.1f ms, x0 %d x1 %d x2 %d x3+ %d, x1 |dev| p95 %.1f ms, max %.1f ms; drawn offset jitter p50 %.1f p95 %.1f max %.1f ms; resets %d",
                self.frames, self.seconds, self.drawnFps, self.mediaFps, self.intervalMedianMs,
                self.intervalsX0, self.intervalsX1, self.intervalsX2, self.intervalsX3Plus, self.intervalDeviationP95Ms, self.intervalMaxMs,
                self.offsetJitterP50Ms, self.offsetJitterP95Ms, self.offsetJitterMaxMs, self.resets
            )
        }
    }

    private static let discontinuityMicroseconds: Int64 = 2_000_000

    private let windowMicroseconds: Int64

    private var hasLast = false
    private var lastRtp: UInt32 = 0
    private var lastTimeMicroseconds: Int64 = 0
    /// Media time of the last frame, unwrapped from the 90 kHz RTP clock, since the last reset.
    private var mediaMicroseconds: Int64 = 0

    private var windowStartMicroseconds: Int64 = 0
    private var windowStartMediaMicroseconds: Int64 = 0
    private var windowFrames = 0
    private var resets = 0
    private var intervals: [Int64] = []
    private var offsets: [Int64] = []

    public init(windowSeconds: Double = 5.0) {
        self.windowMicroseconds = Int64(windowSeconds * 1_000_000.0)
    }

    /// A frame stamped `rtpTimestamp` was drawn at `time`. Returns the window's report when this frame closes it.
    public mutating func add(rtpTimestamp: UInt32, at time: Double) -> Report? {
        if rtpTimestamp == 0 {
            return nil
        }
        let timeMicroseconds = Int64((time * 1_000_000.0).rounded())
        if !self.hasLast {
            self.hasLast = true
            self.lastRtp = rtpTimestamp
            self.lastTimeMicroseconds = timeMicroseconds
            self.restart(at: timeMicroseconds)
            return nil
        }

        // The signed difference unwraps the 32-bit clock.
        let rtpStep = Int32(bitPattern: rtpTimestamp &- self.lastRtp)
        let mediaStep = Int64(rtpStep) * 1000 / 90
        let timeStep = timeMicroseconds - self.lastTimeMicroseconds
        self.lastRtp = rtpTimestamp
        self.lastTimeMicroseconds = timeMicroseconds

        if rtpStep < 0 || abs(mediaStep - timeStep) > CallVideoFrameTimingStats.discontinuityMicroseconds {
            self.resets += 1
            self.restart(at: timeMicroseconds)
            return nil
        }

        self.mediaMicroseconds += mediaStep
        self.windowFrames += 1
        self.intervals.append(mediaStep)
        self.offsets.append(timeMicroseconds - self.mediaMicroseconds)

        if timeMicroseconds - self.windowStartMicroseconds < self.windowMicroseconds {
            return nil
        }
        let report = self.makeReport(at: timeMicroseconds)
        self.resets = 0
        self.windowStartMicroseconds = timeMicroseconds
        self.windowStartMediaMicroseconds = self.mediaMicroseconds
        self.windowFrames = 1
        self.intervals.removeAll(keepingCapacity: true)
        self.offsets.removeAll(keepingCapacity: true)
        self.offsets.append(timeMicroseconds - self.mediaMicroseconds)
        return report
    }

    private mutating func restart(at timeMicroseconds: Int64) {
        self.mediaMicroseconds = 0
        self.windowStartMicroseconds = timeMicroseconds
        self.windowStartMediaMicroseconds = 0
        self.windowFrames = 1
        self.intervals.removeAll(keepingCapacity: true)
        self.offsets.removeAll(keepingCapacity: true)
        self.offsets.append(timeMicroseconds)
    }

    private static func percentile(_ values: [Int64], _ fraction: Double) -> Double {
        if values.isEmpty {
            return 0.0
        }
        let sorted = values.sorted()
        let index = min(max(Int((fraction * Double(sorted.count)).rounded(.up)) - 1, 0), sorted.count - 1)
        return Double(sorted[index])
    }

    private static func median(_ values: [Int64]) -> Int64 {
        if values.isEmpty {
            return 0
        }
        return values.sorted()[values.count / 2]
    }

    private func makeReport(at timeMicroseconds: Int64) -> Report {
        var report = Report()
        report.frames = self.windowFrames
        let span = timeMicroseconds - self.windowStartMicroseconds
        let mediaSpan = self.mediaMicroseconds - self.windowStartMediaMicroseconds
        report.seconds = Double(span) / 1_000_000.0
        if self.windowFrames > 1 && span > 0 {
            report.drawnFps = Double(self.windowFrames - 1) * 1_000_000.0 / Double(span)
        }
        if self.windowFrames > 1 && mediaSpan > 0 {
            report.mediaFps = Double(self.windowFrames - 1) * 1_000_000.0 / Double(mediaSpan)
        }
        report.resets = self.resets

        let intervalMedian = CallVideoFrameTimingStats.median(self.intervals)
        report.intervalMedianMs = Double(intervalMedian) / 1000.0
        var deviations: [Int64] = []
        var maxInterval: Int64 = 0
        for interval in self.intervals {
            maxInterval = max(maxInterval, interval)
            if intervalMedian <= 0 {
                report.intervalsX1 += 1
                continue
            }
            let multiple = (Double(interval) / Double(intervalMedian)).rounded()
            if multiple <= 0.0 {
                report.intervalsX0 += 1
            } else if multiple == 1.0 {
                report.intervalsX1 += 1
                deviations.append(abs(interval - intervalMedian))
            } else if multiple == 2.0 {
                report.intervalsX2 += 1
            } else {
                report.intervalsX3Plus += 1
            }
        }
        report.intervalDeviationP95Ms = CallVideoFrameTimingStats.percentile(deviations, 0.95) / 1000.0
        report.intervalMaxMs = Double(maxInterval) / 1000.0

        let offsetMedian = CallVideoFrameTimingStats.median(self.offsets)
        let jitters = self.offsets.map { abs($0 - offsetMedian) }
        report.offsetJitterP50Ms = CallVideoFrameTimingStats.percentile(jitters, 0.5) / 1000.0
        report.offsetJitterP95Ms = CallVideoFrameTimingStats.percentile(jitters, 0.95) / 1000.0
        report.offsetJitterMaxMs = CallVideoFrameTimingStats.percentile(jitters, 1.0) / 1000.0
        return report
    }
}
