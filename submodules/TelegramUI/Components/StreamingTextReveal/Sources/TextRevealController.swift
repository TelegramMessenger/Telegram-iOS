import Foundation

/// Paces the reveal of a streamed message (a bot's live draft), shared by the text and rich bubbles.
///
/// Text that arrives starts showing within a few frames. Each update sets a deadline: what has arrived is revealed at
/// an even speed and reaches its end by then. The deadline is when the next update is expected (the average interval
/// between updates so far), but never less than `minWindow` (an update that comes early does not make the cursor
/// jump) and never more than `maxWindow` (the cursor trails the stream by at most about that much, however slowly it
/// comes). When the stream ends, the rest is shown within `finishDuration`, speeding up smoothly from the current
/// speed. The bubbles fade each newly revealed glyph in.
///
/// Lengths are in the bubble's units: characters for the text bubble, points of ink width for the rich bubble
/// (`unitsPerCharacter` converts the one speed given in characters, `minCharactersPerSecond`).
public final class TextRevealController {
    // Before two updates have come there is no interval to go by.
    private static let defaultWindow: Double = 0.5
    private static let minWindow: Double = 0.3
    private static let maxWindow: Double = 1.0
    // Past the deadline (the smoothing left a little behind), what is left is shown over this long.
    private static let lateWindow: Double = 0.1
    // A short remainder still moves visibly.
    private static let minCharactersPerSecond: Double = 30.0
    // Longest the finish may take: ~20 frames at 60 Hz, a quick run to the end rather than a jump.
    private static let finishDuration: Double = 0.35
    // How fast the speed follows its target: changes of speed take a few frames, so a new update never jerks.
    private static let velocityTau: Double = 0.08
    private static let gapEwmaAlpha: Double = 0.4
    private static let frameDtCap: Double = 0.05

    public private(set) var revealedCount: Double
    public private(set) var latestLength: Int
    public private(set) var isFinalizing: Bool = false
    private let unitsPerCharacter: Double
    private var velocity: Double = 0.0
    private var averageInterval: Double?
    private var lastArrivalTime: Double?
    private var deadline: Double?
    private var lastFrameTime: Double?
    private var finishCurve: FinishCurve?

    public init(initialRevealedCount: Int, initialLength: Int, unitsPerCharacter: Double = 1.0) {
        self.revealedCount = Double(initialRevealedCount)
        self.latestLength = initialLength
        self.unitsPerCharacter = max(0.0001, unitsPerCharacter)
    }

    public var currentGlyphCount: Int {
        return Int(self.revealedCount)
    }

    public func observeUpdate(latestLength: Int, at now: Double) {
        if latestLength > self.latestLength || self.lastArrivalTime == nil {
            if let lastArrivalTime = self.lastArrivalTime {
                let interval = max(now - lastArrivalTime, 0.001)
                if let averageInterval = self.averageInterval {
                    self.averageInterval = TextRevealController.gapEwmaAlpha * interval + (1.0 - TextRevealController.gapEwmaAlpha) * averageInterval
                } else {
                    self.averageInterval = interval
                }
            }
            self.lastArrivalTime = now
            let window = min(TextRevealController.maxWindow, max(TextRevealController.minWindow, self.averageInterval ?? TextRevealController.defaultWindow))
            self.deadline = now + window
        }
        self.latestLength = latestLength
        if self.revealedCount > Double(latestLength) {
            self.revealedCount = Double(latestLength)
        }
    }

    /// Moves the cursor to `revealedCount`, and the end it reveals towards to `latestLength`, without changing its
    /// speed: the page was laid out anew and its units moved under both (the bubble carries them by content). The next
    /// `observeUpdate` then compares the new length with the old one in the same units. A finish in flight starts over
    /// from here, at the speed it had reached.
    public func rebase(revealedCount: Int, latestLength: Int) {
        if let curve = self.finishCurve {
            self.velocity = curve.rate(at: curve.elapsed)
            self.finishCurve = nil
        }
        self.latestLength = max(0, latestLength)
        self.revealedCount = min(Double(self.latestLength), max(0.0, Double(revealedCount)))
    }

    public func finalize(finalLength: Int) {
        if self.latestLength != finalLength, let curve = self.finishCurve {
            // More text while finishing: start over from the speed reached, not from the stream's.
            self.velocity = curve.rate(at: curve.elapsed)
            self.finishCurve = nil
        }
        self.latestLength = finalLength
        self.isFinalizing = true
        if self.revealedCount > Double(finalLength) {
            self.revealedCount = Double(finalLength)
        }
    }

    public func tick(now: Double) -> (revealedGlyphCount: Int, isComplete: Bool) {
        let dt = min(max(0.0, now - (self.lastFrameTime ?? now)), TextRevealController.frameDtCap)
        self.lastFrameTime = now
        if self.isFinalizing {
            return self.tickFinishing(dt: dt)
        }
        let backlog = max(0.0, Double(self.latestLength) - self.revealedCount)
        var targetVelocity = 0.0
        if backlog > 0.0 {
            let timeLeft = max(TextRevealController.lateWindow, (self.deadline ?? now + TextRevealController.defaultWindow) - now)
            targetVelocity = max(backlog / timeLeft, TextRevealController.minCharactersPerSecond * self.unitsPerCharacter)
        }
        self.velocity += (targetVelocity - self.velocity) * min(1.0, dt / TextRevealController.velocityTau)
        self.revealedCount = min(Double(self.latestLength), self.revealedCount + max(0.0, self.velocity * dt))
        return (Int(self.revealedCount), false)
    }

    // The finish runs on a precomputed curve rather than the chased speed, so its duration is bounded whatever is
    // left. Time advances by the capped frame interval, so a stalled frame (the final message's relayout) cannot skip
    // most of it.
    private func tickFinishing(dt: Double) -> (revealedGlyphCount: Int, isComplete: Bool) {
        var curve = self.finishCurve ?? FinishCurve(
            startCount: self.revealedCount,
            distance: max(0.0, Double(self.latestLength) - self.revealedCount),
            startRate: max(0.0, self.velocity),
            maxDuration: TextRevealController.finishDuration
        )
        curve.elapsed += dt
        self.finishCurve = curve
        if curve.elapsed >= curve.duration {
            self.revealedCount = Double(self.latestLength)
        } else {
            self.revealedCount = min(Double(self.latestLength), curve.startCount + curve.offset(at: curve.elapsed))
        }
        return (Int(self.revealedCount), self.revealedCount >= Double(self.latestLength))
    }
}

/// The finish over time: the speed the reveal had (`startRate`) when that covers the rest within `maxDuration`;
/// otherwise that speed plus a raised-cosine boost, so the whole distance is covered in exactly `maxDuration`. The
/// boost starts and ends with zero acceleration, so the speed-up is smooth at both ends and peaks halfway.
private struct FinishCurve {
    let startCount: Double
    let duration: Double
    let startRate: Double
    let boostPeak: Double
    var elapsed: Double = 0.0

    init(startCount: Double, distance: Double, startRate: Double, maxDuration: Double) {
        self.startCount = startCount
        self.startRate = startRate
        if distance < 1.0 {
            // Less than one unit (a character, or a point of rich text) left: nothing to animate.
            self.duration = 0.0
            self.boostPeak = 0.0
        } else if startRate > 0.0 && distance / startRate <= maxDuration {
            self.duration = distance / startRate
            self.boostPeak = 0.0
        } else {
            self.duration = maxDuration
            // ∫₀ᴰ sin²(πt/D) dt = D/2, so this peak makes the boost cover what the base rate does not.
            self.boostPeak = 2.0 * (distance - startRate * maxDuration) / maxDuration
        }
    }

    func rate(at t: Double) -> Double {
        if self.duration <= 0.0 {
            return self.startRate
        }
        let s = sin(Double.pi * min(t, self.duration) / self.duration)
        return self.startRate + self.boostPeak * s * s
    }

    func offset(at t: Double) -> Double {
        let boost = self.boostPeak * (t / 2.0 - self.duration * sin(2.0 * Double.pi * t / self.duration) / (4.0 * Double.pi))
        return self.startRate * t + boost
    }
}
