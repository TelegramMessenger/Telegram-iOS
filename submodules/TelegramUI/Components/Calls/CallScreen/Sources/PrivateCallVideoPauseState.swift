import Foundation

/// Whether a call video is shown as paused: its last frame blurred, with "Video is paused" over it. It is from the
/// moment the other party reports its video paused until the first frame after it resumes, so the stale last frame
/// never shows sharp in between.
public struct PrivateCallVideoPauseState: Equatable {
    public private(set) var isDisplayedAsPaused: Bool = false
    private var isPaused: Bool = false

    public init() {
    }

    public mutating func update(isPaused: Bool) {
        self.isPaused = isPaused
        if isPaused {
            self.isDisplayedAsPaused = true
        }
    }

    public mutating func frameReceived() {
        if !self.isPaused {
            self.isDisplayedAsPaused = false
        }
    }
}
