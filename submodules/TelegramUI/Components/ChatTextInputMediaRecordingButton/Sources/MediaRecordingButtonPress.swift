import Foundation
import SwiftSignalKit

/// What a press of the recording button is: let go at once, a tap (it switches between voice and video); held, a
/// recording.
///
/// Presses soon after one another are not all taken: a double tap switches once, and a press right after a recording's
/// doesn't begin another while that one is still ending. After a tap a hold is taken, however soon: having switched to
/// video, one holds the button at once, and a press that isn't taken stays without effect however long it is held.
public final class MediaRecordingButtonPress {
    /// How long a press is held before it records.
    public static let holdTimeout: Double = 0.19
    /// How soon after the last press's start (one that switched the mode or recorded) another is a repeated one.
    public static let repeatInterval: Double = 0.4

    /// When the last press that switched the mode or recorded began.
    private var lastPressTime: Double?
    private var lastPressWasTap = false
    private var pressTime: Double = 0.0
    /// Soon after a tap: only a hold counts.
    private var isRepeated = false
    private var holdTimer: SwiftSignalKit.Timer?

    public init() {
    }

    deinit {
        self.holdTimer?.invalidate()
    }

    /// A touch at `time`: whether it is a press at all.
    public func begin(at time: Double) -> Bool {
        let isRepeated = self.lastPressTime.map { abs(time - $0) < Self.repeatInterval } ?? false
        guard !isRepeated || self.lastPressWasTap else {
            return false
        }
        self.pressTime = time
        self.isRepeated = isRepeated
        if !isRepeated {
            self.lastPressTime = time
        }
        self.lastPressWasTap = false
        return true
    }

    /// The press goes on: `onHold` once it has been held long enough.
    public func waitForHold(_ onHold: @escaping () -> Void) {
        self.holdTimer?.invalidate()
        let holdTimer = SwiftSignalKit.Timer(timeout: Self.holdTimeout, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.holdTimer = nil
            self.lastPressTime = self.pressTime
            onHold()
        }, queue: Queue.mainQueue())
        self.holdTimer = holdTimer
        holdTimer.start()
    }

    /// The press was let go. Whether it was a tap to act on.
    public func endedAsTap() -> Bool {
        guard let holdTimer = self.holdTimer else {
            return false
        }
        holdTimer.invalidate()
        self.holdTimer = nil
        self.lastPressWasTap = true
        return !self.isRepeated
    }

    /// The press is over with nothing to act on (slid away, taken by the system).
    public func cancel() {
        self.holdTimer?.invalidate()
        self.holdTimer = nil
    }
}
