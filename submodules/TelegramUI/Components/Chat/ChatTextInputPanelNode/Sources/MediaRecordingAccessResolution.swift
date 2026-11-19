import Foundation

/// What a press on the record button leads to once microphone (and, for a video message, camera) access is resolved.
public enum MediaRecordingAccessResolution: Equatable {
    /// Access was there already: the recording starts under the press.
    case begin
    /// The system asked for access. Its prompt took the touch away from the button, so nothing records whatever the
    /// answer: the button goes back to idle and the next press records (#170).
    case resetToIdle
    /// Access was denied before: the press goes on as the button tracks it, with nothing to record.
    case leaveToTouch
}

public func mediaRecordingAccessResolution(promptedForAccess: Bool, granted: Bool) -> MediaRecordingAccessResolution {
    if promptedForAccess {
        return .resetToIdle
    } else if granted {
        return .begin
    } else {
        return .leaveToTouch
    }
}
