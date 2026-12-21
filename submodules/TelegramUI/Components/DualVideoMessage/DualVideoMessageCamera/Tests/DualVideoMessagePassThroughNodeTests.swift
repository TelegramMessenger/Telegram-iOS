import XCTest
import UIKit
import AsyncDisplayKit
import DualVideoMessageCamera

/// The recording screen's own view covers the window: a touch it would take itself goes through to the chat (once the
/// camera controller's view has turned itself off, from `onReleased`, while the screen flies away).
final class DualVideoMessagePassThroughNodeTests: XCTestCase {
    private func makeNode() -> (node: DualVideoMessagePassThroughNode, child: UIView) {
        let node = DualVideoMessagePassThroughNode()
        node.frame = CGRect(x: 0.0, y: 0.0, width: 100.0, height: 100.0)
        let child = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0))
        node.view.addSubview(child)
        return (node, child)
    }

    func testOwnViewTakesNoTouch() {
        let (node, _) = self.makeNode()
        XCTAssertNil(node.view.hitTest(CGPoint(x: 70.0, y: 70.0), with: nil))
    }

    func testChildTakesItsTouches() {
        let (node, child) = self.makeNode()
        XCTAssertTrue(node.view.hitTest(CGPoint(x: 20.0, y: 20.0), with: nil) === child)
    }

    func testChildTurnedOffLetsTouchesThrough() {
        // As the camera controller's view does at `onReleased`.
        let (node, child) = self.makeNode()
        child.isUserInteractionEnabled = false
        XCTAssertNil(node.view.hitTest(CGPoint(x: 20.0, y: 20.0), with: nil))
    }
}
