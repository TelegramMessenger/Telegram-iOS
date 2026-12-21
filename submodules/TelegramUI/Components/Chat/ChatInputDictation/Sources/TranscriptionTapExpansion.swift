import Foundation

/// The expand half of a tap on a voice or video message's Transcribe button (`ChatMessageInteractiveFileNode
/// .transcribe()`), apart from the node so that it runs in a test.
public enum TranscriptionTapExpansion: Equatable {
    /// The bubble's transcription state (`AudioTranscriptionButtonComponent.TranscriptionState`), as this step reads it.
    public enum State: Equatable {
        case collapsed
        case inProgress
        case expanded
        case locked
    }

    case collapse
    case open
    case none

    /// `atTap`: the state when the button was tapped; `now`: the state once the tap's transcription, if it started one,
    /// has set it. Decided by `atTap`: a start sets `inProgress` and lays the bubble out at once, which opens it on text
    /// stored already, and reading that as an open transcription closed it again in the same tap (a remake over stored
    /// text, 2026-12-03).
    public static func step(atTap: State, now: State) -> TranscriptionTapExpansion {
        switch atTap {
        case .expanded:
            return .collapse
        case .collapsed:
            if case .collapsed = now {
                return .open
            } else {
                return .none
            }
        case .inProgress, .locked:
            return .none
        }
    }
}
