import Foundation
import CoreGraphics

/// The width the field's text keeps clear of on its right for the send button inside the field: that button's own
/// laid-out width, and only while it is shown. In a chat that charges Stars per message the button shows the price
/// ("★ 11250") and widens with it; the text was inset by the mic or star-reaction button outside the field (40 pt),
/// so typed text and the caret ran under the price, while the field's height was measured with the real width (#223).
/// The agent composer reserves its own fixed slot.
func chatTextInputActionControlsWidth(isAgentLayout: Bool, agentTextRightReserve: CGFloat, sendButtonShown: Bool, sendButtonWidth: CGFloat) -> CGFloat {
    if isAgentLayout {
        return agentTextRightReserve
    }
    return sendButtonShown ? sendButtonWidth : 0.0
}
