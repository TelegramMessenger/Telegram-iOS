import Foundation

/// Which edge of a voice or video message's bubble keeps its place on screen when its transcription changes height. A
/// tap on Transcribe asks for the bubble's relayout keeping its top (`ChatMessageFileBubbleContentNode`,
/// `ChatMessageInstantVideoBubbleContentNode`); the text then arrives with an update of the chat's history, which keeps
/// the top too when this says so. The chat's list grows the bubble downward, or, at the chat's bottom, upward until its
/// top reaches the screen's top inset and then downward (`CoreListChatHistoryBackend.keepingEdge`), as a message
/// widget's top anchor does. Apart from the node so that it runs in a test.
public enum TranscriptionResize {
    /// `state`: the bubble's transcription state; `shown`: the text it shows; `next`: the one the update brings (the
    /// stored transcription; a round video's bubble shows the text its video hands it, and asks for its own relayout).
    public static func keepsTop<Text: Equatable>(state: TranscriptionTapExpansion.State, shown: Text?, next: Text?) -> Bool {
        switch state {
        case .inProgress, .expanded:
            return shown != next
        case .collapsed, .locked:
            return false
        }
    }
}
