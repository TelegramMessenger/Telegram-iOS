import Foundation
import CoreGraphics

/// The width the field's text keeps clear of on its right for the send button inside the field: that button's own
/// laid-out width (the field's height is measured with it too), and only while it is shown; the agent composer keeps its
/// own fixed slot. In a chat that charges Stars per message the button shows the price ("★ 11250") and widens with it,
/// and an inset taken from the mic or star-reaction button outside the field left the text running under it (#223).
func chatTextInputActionControlsWidth(isAgentLayout: Bool, agentTextRightReserve: CGFloat, sendButtonShown: Bool, sendButtonWidth: CGFloat) -> CGFloat {
    if isAgentLayout {
        return agentTextRightReserve
    }
    return sendButtonShown ? sendButtonWidth : 0.0
}

/// The width of a recorded voice or video draft's preview, which sits in the field from its left edge to 8 pt short of
/// the send button inside the field. That button is shown whenever there is a draft, and in a chat that charges Stars per
/// message it shows the price and widens with it, so the preview keeps clear of its laid-out width.
func chatTextInputMediaPreviewWidth(fieldWidth: CGFloat, sendButtonWidth: CGFloat) -> CGFloat {
    return fieldWidth - sendButtonWidth - 8.0
}
