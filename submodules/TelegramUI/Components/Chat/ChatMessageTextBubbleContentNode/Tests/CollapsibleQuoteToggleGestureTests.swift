import XCTest
import UIKit
import UIKit.UIGestureRecognizerSubclass
import AsyncDisplayKit
import InteractiveTextComponent
import ChatMessageTextBubbleContentNode

private final class StateRecordingGestureRecognizer: UIGestureRecognizer {
    private(set) var assignedStates: [UIGestureRecognizer.State] = []

    override var state: UIGestureRecognizer.State {
        willSet {
            self.assignedStates.append(newValue)
        }
    }
}

/// Tapping a collapsible quote's toggle in a sent text (issue #204): the text node's own recognizer toggles the quote,
/// and the gestures around the bubble must fail, or the bubble reports the tap as one on the message
/// (`clickThroughMessage`), which dismisses the chat's input, keyboard and all. The spoiler reveal does the same.
final class CollapsibleQuoteToggleGestureTests: XCTestCase {
    private func interactiveTextNode(in node: ASDisplayNode) -> InteractiveTextNode? {
        if let node = node as? InteractiveTextNode {
            return node
        }
        for subnode in node.subnodes ?? [] {
            if let result = self.interactiveTextNode(in: subnode) {
                return result
            }
        }
        return nil
    }

    func testTogglingACollapsibleQuoteFailsTheGesturesAroundTheBubble() {
        let contentNode = ChatMessageTextBubbleContentNode()
        let bubbleView = UIView()
        let bubbleRecognizer = StateRecordingGestureRecognizer(target: nil, action: nil)
        bubbleView.addGestureRecognizer(bubbleRecognizer)
        bubbleView.addSubview(contentNode.view)

        guard let textNode = self.interactiveTextNode(in: contentNode), let requestToggleBlockCollapsed = textNode.requestToggleBlockCollapsed else {
            XCTFail("the bubble's text node takes no quote toggles")
            return
        }
        requestToggleBlockCollapsed(0)

        XCTAssertEqual(bubbleRecognizer.assignedStates, [.failed])
    }
}
