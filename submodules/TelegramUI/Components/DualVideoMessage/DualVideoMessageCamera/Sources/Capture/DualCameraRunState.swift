import Foundation

/// Whether the capture session may start: the screen's last word about it. The microphone's activation completes
/// later, on another queue, so a stop (a press under a second, "continue recording" and Stop at once) can land between
/// `startRunning` and the session's start; that start must then not happen, or the camera (and the torch) come on
/// after the screen asked them off. Each start is a generation: after start, stop, start the first activation's
/// completion (its holder is being released) is stale and must not start the session; only the latest start's does.
/// Session queue only.
struct DualCameraRunState {
    private(set) var wantsRunning = false
    private var generation = 0

    /// Returns the generation the activation's completion carries back.
    mutating func start() -> Int {
        self.wantsRunning = true
        self.generation += 1
        return self.generation
    }

    mutating func stop() {
        self.wantsRunning = false
    }

    /// The start that still holds; nil once stopped.
    var currentGeneration: Int? {
        return self.wantsRunning ? self.generation : nil
    }

    /// The activation's completion, or no activation to wait for: start the session only if still wanted, by this
    /// very start.
    func shouldStartSession(generation: Int) -> Bool {
        return self.wantsRunning && generation == self.generation
    }
}
