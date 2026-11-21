import XCTest
import UIKit
import AsyncDisplayKit
import Display
import ContextUI
@testable import ContextControllerImpl

// The portal transition hands a message's content between the chat and the context menu. Each test checks that the
// content's view, not only its node, ends up where `settle` was asked to put it, and stays in the hierarchy.
final class PortalTransitionStagingTests: XCTestCase {
    private var root: UIView!
    private var containingNode: ContextExtractedContentContainingNode!
    private var surface: UIView!
    private var offsetContainerNode: ASDisplayNode!

    override func setUp() {
        super.setUp()

        self.root = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 800.0))

        // The chat side: a message item's containing node, its content laid out at its bounds.
        self.containingNode = ContextExtractedContentContainingNode()
        self.containingNode.frame = CGRect(x: 0.0, y: 300.0, width: 400.0, height: 200.0)
        self.containingNode.contentNode.frame = self.containingNode.bounds
        self.containingNode.contentRect = CGRect(x: 10.0, y: 10.0, width: 300.0, height: 180.0)
        self.root.addSubview(self.containingNode.view)

        // The chat's transition surface, and the menu's offset container (the portal clone's host).
        self.surface = UIView(frame: self.root.bounds)
        self.root.addSubview(self.surface)
        self.offsetContainerNode = ASDisplayNode()
        self.offsetContainerNode.frame = self.root.bounds
        self.root.addSubview(self.offsetContainerNode.view)
    }

    override func tearDown() {
        self.root = nil
        self.containingNode = nil
        self.surface = nil
        self.offsetContainerNode = nil
        super.tearDown()
    }

    private var contentNode: ContextExtractedContentNode {
        return self.containingNode.contentNode
    }

    private func enter(_ staging: PortalTransitionStaging) throws {
        let layer = staging.enter(
            for: .node(self.containingNode),
            in: self.surface,
            overlayHost: self.offsetContainerNode.view,
            targetScreenRect: CGRect(x: 10.0, y: 100.0, width: 300.0, height: 180.0)
        )
        guard layer != nil else {
            // Without the private portal view the app takes the non-portal path, and these tests cover nothing: a
            // skip on the pinned runner is lost coverage, not a pass.
            throw XCTSkip("_UIPortalView is unavailable")
        }
        XCTAssertNotIdentical(self.contentNode.view.superview, self.containingNode.view)
        XCTAssertNotIdentical(self.contentNode.view.superview, self.offsetContainerNode.view)
    }

    private func assertContentIsBackInTheChat(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertIdentical(self.contentNode.supernode, self.containingNode, file: file, line: line)
        XCTAssertIdentical(self.contentNode.view.superview, self.containingNode.view, file: file, line: line)
        XCTAssertTrue(self.contentNode.view.isDescendant(of: self.root), file: file, line: line)
        XCTAssertTrue(self.surface.subviews.isEmpty, "the staging's wrapper is left in the chat", file: file, line: line)
    }

    // The open: from the chat into the menu.
    func testOpenSettlesTheContentIntoTheMenu() throws {
        let staging = PortalTransitionStaging()
        try self.enter(staging)

        staging.settle(into: .offsetContainer(self.offsetContainerNode))

        XCTAssertIdentical(self.contentNode.supernode, self.offsetContainerNode)
        XCTAssertIdentical(self.contentNode.view.superview, self.offsetContainerNode.view)
        XCTAssertTrue(self.surface.subviews.isEmpty)
    }

    // The ordinary dismiss: the open has ended, so the dismiss stages the content from the menu.
    func testDismissAfterTheOpenSettlesTheContentBackIntoTheChat() throws {
        let open = PortalTransitionStaging()
        try self.enter(open)
        open.settle(into: .offsetContainer(self.offsetContainerNode))

        let dismiss = PortalTransitionStaging()
        try self.enter(dismiss)
        dismiss.settle(into: .original)

        self.assertContentIsBackInTheChat()
    }

    // A dismiss staging content that was never settled into the menu: `enter` moves only the content's view, so the
    // node tree still names the chat's containing node as its parent (#290).
    func testDismissOfContentThatNeverReachedTheMenuSettlesItBackIntoTheChat() throws {
        let dismiss = PortalTransitionStaging()
        try self.enter(dismiss)
        XCTAssertIdentical(self.contentNode.supernode, self.containingNode)

        dismiss.settle(into: .original)

        self.assertContentIsBackInTheChat()
    }

    // A dismiss tapped while the open still travels, in the order the presentation node hands the content over: the
    // open's staging is settled into the menu first, then the dismiss stages the content from there. A settle of the
    // open's staging arriving later (its travel completion) leaves the content in the dismiss's (#290). That the
    // completion settles the open's staging and not the current one is the presentation node's, not tested here.
    func testDismissDuringTheOpenSettlesTheContentBackIntoTheChat() throws {
        let open = PortalTransitionStaging()
        try self.enter(open)

        open.settle(into: .offsetContainer(self.offsetContainerNode))
        let dismiss = PortalTransitionStaging()
        try self.enter(dismiss)

        // The open's travel completion.
        open.settle(into: .offsetContainer(self.offsetContainerNode))
        XCTAssertFalse(self.surface.subviews.isEmpty, "the dismiss's wrapper must stay until the dismiss ends")
        XCTAssertNotIdentical(self.contentNode.view.superview, self.offsetContainerNode.view)

        dismiss.settle(into: .original)

        self.assertContentIsBackInTheChat()
    }
}
