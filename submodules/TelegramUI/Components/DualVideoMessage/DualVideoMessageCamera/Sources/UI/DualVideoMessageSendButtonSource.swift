import AccountContext
import AsyncDisplayKit
import UIKit

/// The preview's Send as the chat's send menu takes it (`sourceSendButton`): an empty 40-point square on the button.
/// The menu draws a copy of the button there while it is up, and asks the view's node how: at the size the button is
/// drawn at (a plain view's copy starts pressed in, at 0.75, and pops), and, 40 points high, as a 34-point circle,
/// about the bar's 37×33 capsule, from the start to the end. Hiding the square, as the menu does while its copy is up,
/// hides the button.
///
/// The bar is live glass, which swells under the finger that holds Send (UIKit's press, drawn only: the views keep
/// their frames), so the menu opens with the square where the button is drawn and at that scale (`placement`), and it
/// goes back to the button's place once the menu is in, for the copy to come back where the button is again.
final class DualVideoMessageSendButtonSource: ASDisplayNode, ChatSendMessageActionSheetControllerSourceSendButtonNode {
    static let side: CGFloat = 40.0

    /// Where it stands, in the coordinates of the button's centre.
    static func frame(centeredOn center: CGPoint) -> CGRect {
        return CGRect(x: center.x - Self.side / 2.0, y: center.y - Self.side / 2.0, width: Self.side, height: Self.side)
    }

    /// The square for a button drawn at `drawnButtonFrame` (in the square's superview's coordinates), whose own size
    /// is `buttonSize`, and the scale it is drawn at.
    static func placement(drawnButtonFrame: CGRect, buttonSize: CGSize) -> (frame: CGRect, scale: CGFloat) {
        let frame = Self.frame(centeredOn: CGPoint(x: drawnButtonFrame.midX, y: drawnButtonFrame.midY))
        guard buttonSize.height > 0.0, drawnButtonFrame.height > 0.0 else {
            return (frame, 1.0)
        }
        return (frame, drawnButtonFrame.height / buttonSize.height)
    }

    /// The scale the menu's copy starts at (`placement`).
    var displayScale: CGFloat = 1.0

    init(button: UIView) {
        super.init()
        self.setViewBlock({
            let view = SourceView()
            view.button = button
            view.isUserInteractionEnabled = false
            return view
        })
    }

    func makeCustomContents() -> UIView? {
        return nil
    }

    var sendButtonDisplayScale: CGFloat? {
        return self.displayScale
    }
}

private final class SourceView: UIView {
    weak var button: UIView?

    override var isHidden: Bool {
        didSet {
            self.button?.isHidden = self.isHidden
        }
    }
}
