import XCTest
import UIKit
import ChatMessageTextBubbleContentNode

/// A sent text flies from the input field into its bubble. The bubble wraps it at a greater width into fewer lines than
/// the field, and a tall text in the field is scrolled to its end (issue #138): the text must start where the field's
/// last line was, not with an empty band under it.
final class SendTransitionTextOffsetTests: XCTestCase {
    // The bubble's text node: a 2.0 inset over the first line, 5.0 under the last.
    private let bubbleTextFrame = CGRect(x: 10.0, y: 6.0, width: 333.0, height: 576.0)

    func testMultilineTextStartsWithItsBottomOnTheInputFieldsBottomWhereverTheFieldIsScrolled() {
        // A field as tall as its text (unscrolled), and one showing the last 290 points of a 700-point text.
        for (sourceFrame, scrollOffset) in [
            (CGRect(x: 12.0, y: 4.0, width: 250.0, height: 640.0), 0.0 as CGFloat),
            (CGRect(x: 12.0, y: 4.0, width: 250.0, height: 290.0), 410.0 as CGFloat)
        ] {
            let offset = ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY(sourceFrame: sourceFrame, scrollOffset: scrollOffset, textFrame: self.bubbleTextFrame, crossfadesFromSource: false)

            XCTAssertEqual(self.bubbleTextFrame.maxY + offset, sourceFrame.maxY)
        }
    }

    func testCrossfadedSingleLineStartsOnTheInputFieldsLine() {
        // The field's line starts 4.5 under its text view's top at the default sizes (`chatTextInputFieldVerticalInsets`),
        // scrolled by 4.0; the bubble's 2.0 under its text node's top.
        let sourceFrame = CGRect(x: 12.0, y: 4.0, width: 250.0, height: 33.0)
        let textFrame = CGRect(x: 10.0, y: 6.0, width: 120.0, height: 29.0)
        let offset = ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY(sourceFrame: sourceFrame, scrollOffset: 4.0, textFrame: textFrame, crossfadesFromSource: true)

        XCTAssertEqual(textFrame.minY + 2.0 + offset, sourceFrame.minY + 4.5 - 4.0, accuracy: 0.5)
    }
}
