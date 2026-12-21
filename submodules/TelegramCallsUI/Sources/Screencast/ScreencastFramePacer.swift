import Foundation

/// What the pacer does with a captured frame.
enum ScreencastFrameDecision: Equatable {
    case send
    /// The capturer is still converting the previous frame.
    case heldBackInFlight
    /// Less than 0.75 of the frame interval after the last frame sent.
    case heldBackTooSoon
}

/// Decides which captured screen frames go to the encoder.
///
/// - At most `maxFramesPerSecond`: a frame is accepted when at least 0.75 of the frame interval
///   has passed since the last accepted one, so a 120 Hz display yields 60 and a jittery 60 Hz
///   stream keeps every frame.
/// - Nothing while the previous frame is still being processed (backpressure: queued frames
///   would hold the capture's buffer pool).
/// - The capture sends nothing while the screen does not change, which would leave a viewer who
///   joins, or a receiver asking for a keyframe, without a picture: `shouldRepeatLastFrame` says
///   when to send the last frame again, every `idleRepeatInterval`.
///
/// All times are seconds on one clock.
struct ScreencastFramePacer {
    private let minimumInterval: Double
    private let idleRepeatInterval: Double

    private var lastAcceptedTimestamp: Double?
    private var lastSentTimestamp: Double?

    init(maxFramesPerSecond: Double = 60.0, idleRepeatInterval: Double = 0.5) {
        self.minimumInterval = 0.75 / maxFramesPerSecond
        self.idleRepeatInterval = idleRepeatInterval
    }

    /// Whether the frame of `timestamp` goes to the encoder, and if not, why (a busy capturer first).
    mutating func decide(timestamp: Double, isPreviousFrameInFlight: Bool) -> ScreencastFrameDecision {
        if isPreviousFrameInFlight {
            return .heldBackInFlight
        }
        if let lastAcceptedTimestamp = self.lastAcceptedTimestamp, timestamp - lastAcceptedTimestamp < self.minimumInterval {
            return .heldBackTooSoon
        }
        self.lastAcceptedTimestamp = timestamp
        self.lastSentTimestamp = timestamp
        return .send
    }

    mutating func shouldAccept(timestamp: Double, isPreviousFrameInFlight: Bool) -> Bool {
        return self.decide(timestamp: timestamp, isPreviousFrameInFlight: isPreviousFrameInFlight) == .send
    }

    mutating func shouldRepeatLastFrame(now: Double, isPreviousFrameInFlight: Bool) -> Bool {
        if isPreviousFrameInFlight {
            return false
        }
        guard let lastSentTimestamp = self.lastSentTimestamp else {
            return false
        }
        if now - lastSentTimestamp < self.idleRepeatInterval {
            return false
        }
        self.lastSentTimestamp = now
        return true
    }
}

/// When to hand captured frames to the capturer: the pacer's rules, applied to frames as they arrive
/// and to a periodic tick (every 0.1 s).
///
/// A frame the pacer holds back (too soon after the last one, or the capturer still busy) is sent only
/// once the stream has gone quiet for `quietInterval`: while frames keep arriving the next one goes out
/// on time anyway, and sending the held-back one in between would put a stale frame among fresh ones
/// and push the next fresh one past the rate limit (a stutter). Once quiet, it matters: it is the last
/// image of a scroll, which would otherwise never reach the peer. After that, the tick repeats the
/// latest frame while the screen stays still.
struct ScreencastFrameScheduler {
    enum TickAction {
        case none
        /// Send the latest frame, held back until now.
        case sendLatest
        /// Send the latest frame again (the screen has not changed).
        case repeatLatest
    }

    private var pacer: ScreencastFramePacer
    private let quietInterval: Double
    /// Arrival time of the latest frame, while it has not been sent.
    private var heldBackSince: Double?

    init(maxFramesPerSecond: Double = 60.0, idleRepeatInterval: Double = 0.5, quietInterval: Double = 0.05) {
        self.pacer = ScreencastFramePacer(maxFramesPerSecond: maxFramesPerSecond, idleRepeatInterval: idleRepeatInterval)
        self.quietInterval = quietInterval
    }

    /// A frame with a new image arrived at `now` (it is now the latest). `.send`: send it now.
    mutating func frameArrived(at now: Double, isPreviousFrameInFlight: Bool) -> ScreencastFrameDecision {
        let decision = self.pacer.decide(timestamp: now, isPreviousFrameInFlight: isPreviousFrameInFlight)
        self.heldBackSince = decision == .send ? nil : now
        return decision
    }

    mutating func tick(at now: Double, isPreviousFrameInFlight: Bool) -> TickAction {
        if let heldBackSince = self.heldBackSince {
            if now - heldBackSince >= self.quietInterval && self.pacer.shouldAccept(timestamp: now, isPreviousFrameInFlight: isPreviousFrameInFlight) {
                self.heldBackSince = nil
                return .sendLatest
            }
            return .none
        }
        if self.pacer.shouldRepeatLastFrame(now: now, isPreviousFrameInFlight: isPreviousFrameInFlight) {
            return .repeatLatest
        }
        return .none
    }
}

/// The frame the capturer is converting (`injectSampleBuffer` until its completion), which holds the
/// next one back: for at most `maxDuration`, so a completion that never arrives cannot freeze the share.
/// All times are seconds on one clock.
struct ScreencastFrameInFlight {
    private let maxDuration: Double
    private var sentAt: Double?
    private var generation: UInt64 = 0

    init(maxDuration: Double = 1.0) {
        self.maxDuration = maxDuration
    }

    /// A frame went to the capturer at `now`; its completion passes the returned generation back.
    mutating func sent(at now: Double) -> UInt64 {
        self.generation += 1
        self.sentAt = now
        return self.generation
    }

    /// The capturer finished the frame of `generation`. Only the latest frame's completion counts: an older
    /// frame completing late (a media-thread stall past `maxDuration`) leaves the newer one in flight.
    mutating func completed(generation: UInt64) {
        if generation == self.generation {
            self.sentAt = nil
        }
    }

    /// A new capture: nothing in flight, and no earlier frame's completion counts.
    mutating func reset() {
        self.generation += 1
        self.sentAt = nil
    }

    func isInFlight(at now: Double) -> Bool {
        guard let sentAt = self.sentAt else {
            return false
        }
        return now - sentAt < self.maxDuration
    }
}

/// The size captured frames are handed to the call at.
enum ScreencastCaptureSize {
    /// At most 1 Mpx: at the screencast's 2 Mbit/s and 60 fps, about the camera's bits per pixel (a
    /// phone's screen is 2.5 to 5.7 Mpx); tgcalls sizes the lower layers from it.
    static let maxPixelCount: Double = 1_000_000

    /// A frame of `width` x `height` brought down to `maxPixelCount` (aspect kept, never enlarged), both
    /// sides rounded down to a multiple of 4, at least 4. The capturer trims every frame to a multiple of
    /// 4 and, when that changes the size, copies and rescales the whole frame on the CPU first
    /// (`CustomExternalCapturer passPixelBuffer`).
    static func encodedSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let pixels = Double(width) * Double(height)
        let scale = pixels > maxPixelCount ? (maxPixelCount / pixels).squareRoot() : 1.0
        func side(_ value: Int) -> Int {
            let scaled = Int((Double(value) * scale).rounded(.down))
            return max(4, scaled - scaled % 4)
        }
        return (side(width), side(height))
    }
}

/// `SCFrameStatus` values, without ScreenCaptureKit (which the simulator SDK lacks).
enum ScreencastFrameStatus {
    /// complete (0) and started (4) carry a new image; idle (1), blank (2), suspended (3),
    /// stopped (5) and a missing status do not.
    static func carriesImage(statusRawValue: Int?) -> Bool {
        switch statusRawValue {
        case 0, 4:
            return true
        default:
            return false
        }
    }
}
