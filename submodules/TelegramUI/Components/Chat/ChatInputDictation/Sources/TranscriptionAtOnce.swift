import Foundation

/// A voice message's transcription, shown at once when the device has it (specs
/// 2026-12-14-voice-transcription-shown-at-once and 2026-12-15-voice-transcript-preview-and-word-tint): a finished stored
/// text shows under the waveform without a tap, as a preview of three lines until that is tapped, and the Transcribe
/// button, then a chevron, folds it a step at a time. Everything else is as a Transcribe tap has always shown it. The
/// decisions of `ChatMessageInteractiveFileNode`, apart from the node so that they run in a test.
public enum TranscriptionAtOnce {
    /// The transcription stored on the message (`AudioTranscriptionMessageAttribute`), as this reads it.
    public enum Stored: Equatable {
        case none
        case pending
        case error
        case finished
    }

    public struct Decision: Equatable {
        /// A bubble with no transcription open (`collapsed`) shows its text without a tap.
        public var showsTextAtOnce: Bool
        /// The text shows as its preview, where it has one (the bubble decides that by the layout).
        public var isPreview: Bool
        /// The button folds the text a step at a time (`fold(isPreview:hasPreview:)`) rather than closing it.
        public var foldsInSteps: Bool

        public init(showsTextAtOnce: Bool, isPreview: Bool, foldsInSteps: Bool) {
            self.showsTextAtOnce = showsTextAtOnce
            self.isPreview = isPreview
            self.foldsInSteps = foldsInSteps
        }
    }

    /// `offersTranscribe`: whether the bubble offers the button (Premium, the device, the trial; never in a preview,
    /// view-once or a non-regular namespace): the text shows at once only there. `isRoundVideo`: a round video's
    /// transcription bubble, left as it was. `retranscribesEveryTime`: Debug Settings ▸ "Speech: Re-transcribe Every Time"
    /// on the device's path, whose point is re-running, left as it was. `showsWholeText`: the preview was tapped, or a
    /// Transcribe tap asked for the text. `isFolded`: the chevron folded the text away.
    public static func decide(stored: Stored, state: TranscriptionTapExpansion.State, offersTranscribe: Bool, isRoundVideo: Bool, retranscribesEveryTime: Bool, showsWholeText: Bool, isFolded: Bool) -> Decision {
        guard offersTranscribe, !isRoundVideo, !retranscribesEveryTime, stored == .finished else {
            return Decision(showsTextAtOnce: false, isPreview: false, foldsInSteps: false)
        }
        let showsTextAtOnce: Bool
        switch state {
        case .collapsed, .locked:
            showsTextAtOnce = !isFolded
        case .inProgress, .expanded:
            showsTextAtOnce = false
        }
        return Decision(showsTextAtOnce: showsTextAtOnce, isPreview: !showsWholeText, foldsInSteps: true)
    }

    /// What a tap on the chevron leaves.
    public enum Fold: Equatable {
        /// The text's preview.
        case preview
        /// No text: a plain voice message, whose button opens the whole text again.
        case away
    }

    /// One step a tap (the user, 2026-12-15). `hasPreview`: the text is longer than its preview.
    public static func fold(isPreview: Bool, hasPreview: Bool) -> Fold {
        return hasPreview && !isPreview ? .preview : .away
    }
}
