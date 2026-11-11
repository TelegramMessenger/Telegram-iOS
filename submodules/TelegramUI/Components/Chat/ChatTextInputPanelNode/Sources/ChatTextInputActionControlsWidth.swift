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
