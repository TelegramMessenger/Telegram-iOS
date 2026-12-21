import Foundation
import CoreGraphics

/// Where the floating player's decoration puts its content node.
public enum DualRoundVideoOverlayContentFrame {
    /// `size` is the decoration's layout size (the canvas for a dual message). A dual message's content draws the whole
    /// canvas. A plain round video takes the size as it is when the content is attached (`atAttach`: the half-point
    /// outset comes with the next layout), and the size outset by half a point on every side in later layouts.
    public static func frame(size: CGSize, isDual: Bool, atAttach: Bool) -> CGRect {
        let frame = CGRect(origin: CGPoint(), size: size)
        if isDual || atAttach {
            return frame
        }
        return frame.insetBy(dx: -0.5, dy: -0.5)
    }
}
