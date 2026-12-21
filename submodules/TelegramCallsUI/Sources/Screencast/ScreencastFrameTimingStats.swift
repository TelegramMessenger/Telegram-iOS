import Foundation

/// The in-app screen capture's frame timing over one stats window, for the log (`takeSummary`): how many
/// images ScreenCaptureKit delivered and why the scheduler held some back, the display-time intervals of all
/// images and of the frames sent, in 1/60 s frame intervals, how far the interval between two sent frames
/// differs from the interval between their display times, the delay from display to arrival, and how long the
/// capturer took to convert a frame.
///
/// The capturer stamps a frame with the time it takes it (`CustomExternalCapturer`), and the viewer plays
/// frames at their stamps; a send interval that differs from the display interval moves the frame on the
/// viewer's screen by the difference. Display times are ScreenCaptureKit's `SCStreamFrameInfo.displayTime`
/// (when the window server displayed the frame), in seconds on the clock of `CACurrentMediaTime`.
struct ScreencastFrameTimingStats {
    /// Display-time intervals, in frame intervals.
    struct Intervals: Equatable {
        /// Under 0.75: a display faster than 60 Hz.
        var half = 0
        /// 0.75 to 1.25.
        var one = 0
        /// 1.25 to 1.75.
        var oneAndHalf = 0
        /// 1.75 to 2.25: one frame skipped.
        var two = 0
        /// 2.25 and more.
        var longer = 0

        init(half: Int = 0, one: Int = 0, oneAndHalf: Int = 0, two: Int = 0, longer: Int = 0) {
            self.half = half
            self.one = one
            self.oneAndHalf = oneAndHalf
            self.two = two
            self.longer = longer
        }

        mutating func add(_ interval: Double, frameInterval: Double) {
            let units = interval / frameInterval
            if units < 0.75 {
                self.half += 1
            } else if units < 1.25 {
                self.one += 1
            } else if units < 1.75 {
                self.oneAndHalf += 1
            } else if units < 2.25 {
                self.two += 1
            } else {
                self.longer += 1
            }
        }

        var description: String {
            return "0.5x \(self.half) 1x \(self.one) 1.5x \(self.oneAndHalf) 2x \(self.two) longer \(self.longer)"
        }
    }

    let frameInterval: Double

    private(set) var images = 0
    private(set) var imagesWithoutDisplayTime = 0
    /// Sent on arrival.
    private(set) var sent = 0
    /// Held back, then sent once the stream went quiet.
    private(set) var sentAfterQuiet = 0
    private(set) var heldBackInFlight = 0
    private(set) var heldBackTooSoon = 0
    private(set) var imageIntervals = Intervals()
    private(set) var sentIntervals = Intervals()
    /// Per two consecutive sent frames, in seconds: the interval they were sent at minus the interval of
    /// their display times.
    private(set) var sendSkews: [Double] = []
    /// Per image, in seconds: its arrival minus its display time.
    private(set) var displayToArrival: [Double] = []
    /// Per frame handed to the capturer, in seconds: until the capturer's completion.
    private(set) var conversions: [Double] = []

    /// Carried over windows: the last image's display time, and the last sent frame's.
    private var lastImageDisplayTime: Double?
    private var lastSent: (displayTime: Double, sentAt: Double)?

    init(frameInterval: Double = 1.0 / 60.0) {
        self.frameInterval = frameInterval
    }

    /// An image arrived at `now`, displayed at `displayTime` (nil: none attached), and the scheduler decided.
    mutating func imageArrived(displayTime: Double?, at now: Double, decision: ScreencastFrameDecision) {
        self.images += 1
        guard let displayTime else {
            self.imagesWithoutDisplayTime += 1
            self.lastImageDisplayTime = nil
            if decision == .send {
                self.sent += 1
                self.lastSent = nil
            }
            self.count(decision)
            return
        }
        self.displayToArrival.append(now - displayTime)
        if let lastImageDisplayTime = self.lastImageDisplayTime {
            self.imageIntervals.add(displayTime - lastImageDisplayTime, frameInterval: self.frameInterval)
        }
        self.lastImageDisplayTime = displayTime
        self.count(decision)
        if decision == .send {
            self.sent += 1
            self.frameSent(displayTime: displayTime, at: now)
        }
    }

    /// The latest image, held back, was sent at `now`.
    mutating func heldBackFrameSent(displayTime: Double?, at now: Double) {
        self.sentAfterQuiet += 1
        if let displayTime {
            self.frameSent(displayTime: displayTime, at: now)
        } else {
            self.lastSent = nil
        }
    }

    mutating func conversionCompleted(duration: Double) {
        self.conversions.append(duration)
    }

    /// The window's line; its counts start again, while the intervals continue from the last frames.
    mutating func takeSummary() -> String {
        let skews = self.sendSkews.map { abs($0) }
        let line = "capture timing: images \(self.images) (without display time \(self.imagesWithoutDisplayTime)), sent \(self.sent) + \(self.sentAfterQuiet) after quiet, held back \(self.heldBackInFlight) in flight + \(self.heldBackTooSoon) too soon; image intervals \(self.imageIntervals.description); sent intervals \(self.sentIntervals.description); |send - display interval| ms \(ScreencastFrameTimingStats.percentiles(skews)); display to arrival ms \(ScreencastFrameTimingStats.percentiles(self.displayToArrival)); conversion ms \(ScreencastFrameTimingStats.percentiles(self.conversions))"
        self.images = 0
        self.imagesWithoutDisplayTime = 0
        self.sent = 0
        self.sentAfterQuiet = 0
        self.heldBackInFlight = 0
        self.heldBackTooSoon = 0
        self.imageIntervals = Intervals()
        self.sentIntervals = Intervals()
        self.sendSkews = []
        self.displayToArrival = []
        self.conversions = []
        return line
    }

    /// A mach absolute time in seconds, for a timebase of `numer` / `denom` nanoseconds per tick.
    static func seconds(machAbsoluteTime: UInt64, numer: UInt32, denom: UInt32) -> Double {
        return Double(machAbsoluteTime) * Double(numer) / Double(denom) / 1_000_000_000.0
    }

    private mutating func count(_ decision: ScreencastFrameDecision) {
        switch decision {
        case .send:
            break
        case .heldBackInFlight:
            self.heldBackInFlight += 1
        case .heldBackTooSoon:
            self.heldBackTooSoon += 1
        }
    }

    private mutating func frameSent(displayTime: Double, at now: Double) {
        if let lastSent = self.lastSent {
            let displayInterval = displayTime - lastSent.displayTime
            self.sentIntervals.add(displayInterval, frameInterval: self.frameInterval)
            self.sendSkews.append((now - lastSent.sentAt) - displayInterval)
        }
        self.lastSent = (displayTime, now)
    }

    /// "p50 a p95 b max c" in milliseconds (nearest rank), or dashes without values.
    private static func percentiles(_ values: [Double]) -> String {
        guard !values.isEmpty else {
            return "p50 - p95 - max -"
        }
        let sorted = values.sorted()
        func rank(_ q: Double) -> Double {
            let index = min(sorted.count - 1, max(0, Int((q * Double(sorted.count)).rounded(.up)) - 1))
            return sorted[index]
        }
        func ms(_ value: Double) -> String {
            return String(format: "%.1f", value * 1000.0)
        }
        return "p50 \(ms(rank(0.5))) p95 \(ms(rank(0.95))) max \(ms(sorted[sorted.count - 1]))"
    }
}
