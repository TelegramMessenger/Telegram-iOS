import XCTest
import UIKit
import Display
import InteractiveTextComponent

/// A text node draws its text off the main thread, some time after it is laid out. A sent message's bubble takes over
/// from the input field in the first frame of the send transition, and a tall text is not drawn by then: the bubble
/// flies empty (issue #138). `displayContentsImmediately()` draws it on the spot.
final class InteractiveTextImmediateDisplayTests: XCTestCase {
    private func makeAppliedNode() -> InteractiveTextNode {
        let font = UIFont.systemFont(ofSize: 17.0)
        let string = NSAttributedString(string: (0 ..< 12).map { "• Line \($0) of a tall message that wraps over several lines." }.joined(separator: "\n"), attributes: [.font: font, .foregroundColor: UIColor.black])

        let node = InteractiveTextNode()
        XCTAssertTrue(node.displaysAsynchronously)
        let (layout, apply) = InteractiveTextNode.asyncLayout(node)(InteractiveTextNodeLayoutArguments(
            attributedString: string,
            maximumNumberOfLines: 0,
            truncationType: .end,
            constrainedSize: CGSize(width: 300.0, height: 10000.0)
        ))
        XCTAssertGreaterThan(layout.numberOfLines, 1)
        let _ = apply(InteractiveTextNode.ApplyArguments(
            animation: .None,
            spoilerTextColor: .black,
            spoilerEffectColor: .black,
            areContentAnimationsEnabled: false,
            spoilerExpandRect: nil
        ))
        node.frame = CGRect(origin: CGPoint(), size: layout.size)
        return node
    }

    private func hasDrawnContents(_ layer: CALayer) -> Bool {
        if layer.contents != nil {
            return true
        }
        for sublayer in layer.sublayers ?? [] {
            if self.hasDrawnContents(sublayer) {
                return true
            }
        }
        return false
    }

    func testTextIsNotDrawnRightAfterApply() {
        let node = self.makeAppliedNode()
        XCTAssertFalse(self.hasDrawnContents(node.layer))
    }

    func testDisplayContentsImmediatelyDrawsTheText() {
        let node = self.makeAppliedNode()
        node.displayContentsImmediately()
        XCTAssertTrue(self.hasDrawnContents(node.layer))
    }
}
