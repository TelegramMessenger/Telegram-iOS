import Foundation
import CoreGraphics

/// Whether a tap that reached the panel's own view dismisses input, as a tap on the chat history does (#225). The
/// panel's glass containers pass a touch on none of their content through to the panel, so a tap on the empty area
/// beside a tall input field (above the attach and AI buttons, or right of the field) landed there and did nothing.
/// `controlFrames` are the panel's visible subviews (its controls, the input field among them), in the panel's
/// coordinates: a touch within one (the field's padding, a glass capsule's edge) keeps doing nothing. A recording keeps
/// every tap.
func textInputPanelTapDismissesInput(location: CGPoint, controlFrames: [CGRect], isRecordingMedia: Bool) -> Bool {
    if isRecordingMedia {
        return false
    }
    return !controlFrames.contains(where: { $0.contains(location) })
}
