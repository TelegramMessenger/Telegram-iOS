import XCTest
import UIKit
import ChatMessageTextBubbleContentNode

/// A sent text flies from the input field into its bubble. The bubble wraps it at a greater width into fewer lines than
/// the field, and a tall text in the field is scrolled to its end (issue #138): the text must start where the field's
/// last line was, not with an empty band under it.
final class SendTransitionTextOffsetTests: XCTestCase {
    // The bubble's text node: a 2.0 inset over the first line, 5.0 under the last.
    private let bubbleTextFrame = CGRect(x: 10.0, y: 6.0, width: 333.0, height: 576.0)

    func testTallTextStartsWithItsLastLineOnTheInputFieldsLastLine() {
        // The field shows its last 290 points of a 700-point text, scrolled by 410.
        let sourceFrame = CGRect(x: 12.0, y: 4.0, width: 250.0, height: 290.0)
        let offset = ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY(sourceFrame: sourceFrame, scrollOffset: 410.0, textFrame: self.bubbleTextFrame, crossfadesFromSource: false)

        XCTAssertEqual(self.bubbleTextFrame.maxY + offset, sourceFrame.maxY)
    }

    func testTextThatFitsTheFieldStartsWithItsLastLineOnTheFieldsLastLine() {
        // Unscrolled: the field is as tall as its text, which wraps into more lines than in the bubble.
        let sourceFrame = CGRect(x: 12.0, y: 4.0, width: 250.0, height: 640.0)
        let offset = ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY(sourceFrame: sourceFrame, scrollOffset: 0.0, textFrame: self.bubbleTextFrame, crossfadesFromSource: false)

        XCTAssertEqual(self.bubbleTextFrame.maxY + offset, sourceFrame.maxY)
    }

    func testSingleLineKeepsItsFirstLineOnTheCrossfadedCopy() {
        let sourceFrame = CGRect(x: 12.0, y: 4.0, width: 250.0, height: 33.0)
        let textFrame = CGRect(x: 10.0, y: 6.0, width: 120.0, height: 29.0)
        let offset = ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY(sourceFrame: sourceFrame, scrollOffset: 0.0, textFrame: textFrame, crossfadesFromSource: true)

        XCTAssertEqual(offset, sourceFrame.minY - (textFrame.minY - 3.0))
    }
}
