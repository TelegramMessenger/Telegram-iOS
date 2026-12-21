import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// The chat under the recording screen stands still (a picture of itself in its place, its own view out of the
/// compositor's work) only while the screen covers it whole and nothing of the chat's is in use: the blur in, no finger
/// on the chat's own button, the screen not letting it go. The picture takes the view's place exactly, and gives it
/// back as it was.
final class DualVideoMessageChatStandInTests: XCTestCase {
    func testACoveredChatStandsStill() {
        XCTAssertTrue(DualVideoMessageChatStandIn.holdsChat(blurIn: true, pressHeld: false, leaving: false))
    }

    func testNotBeforeTheBlurIsIn() {
        XCTAssertFalse(DualVideoMessageChatStandIn.holdsChat(blurIn: false, pressHeld: false, leaving: false))
    }

    func testNotWhileAFingerHoldsTheChatsButton() {
        XCTAssertFalse(DualVideoMessageChatStandIn.holdsChat(blurIn: true, pressHeld: true, leaving: false))
    }

    func testNotOnceTheScreenLetsTheChatGo() {
        XCTAssertFalse(DualVideoMessageChatStandIn.holdsChat(blurIn: true, pressHeld: false, leaving: true))
    }

    // A layer kept out of screenshots (a copy-protected message, paid media, a protected pinned message) must not go
    // into a picture: none is taken of a chat that shows one.
    private func makeTree() -> (root: CALayer, child: CALayer, grandchild: CALayer) {
        let root = CALayer()
        let child = CALayer()
        let grandchild = CALayer()
        root.addSublayer(CALayer())
        root.addSublayer(child)
        child.addSublayer(grandchild)
        return (root, child, grandchild)
    }

    func testAProtectedLayerDeepInsideIsFound() {
        let tree = self.makeTree()
        XCTAssertTrue(DualVideoMessageChatStandIn.showsProtectedLayer(in: tree.root, isProtected: { $0 === tree.grandchild }))
    }

    func testTheRootItselfCounts() {
        let tree = self.makeTree()
        XCTAssertTrue(DualVideoMessageChatStandIn.showsProtectedLayer(in: tree.root, isProtected: { $0 === tree.root }))
    }

    func testNoProtectedLayerNoneFound() {
        let tree = self.makeTree()
        XCTAssertFalse(DualVideoMessageChatStandIn.showsProtectedLayer(in: tree.root, isProtected: { _ in false }))
    }

    func testAProtectedLayerUnderAHiddenOneIsNotShown() {
        let tree = self.makeTree()
        tree.child.isHidden = true
        XCTAssertFalse(DualVideoMessageChatStandIn.showsProtectedLayer(in: tree.root, isProtected: { $0 === tree.grandchild }))
    }

    private func makeChat() -> (superview: UIView, below: UIView, view: UIView, above: UIView) {
        let superview = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 375.0, height: 812.0))
        let below = UIView(frame: superview.bounds)
        let view = UIView(frame: CGRect(x: 0.0, y: 20.0, width: 375.0, height: 792.0))
        let above = UIView(frame: superview.bounds)
        superview.addSubview(below)
        superview.addSubview(view)
        superview.addSubview(above)
        return (superview, below, view, above)
    }

    func testThePictureTakesTheViewsPlace() {
        let chat = self.makeChat()
        let picture = UIView()
        let standIn = ViewStandIn(for: chat.view, picture: { _ in picture })
        XCTAssertNotNil(standIn)
        XCTAssertTrue(chat.view.isHidden)
        XCTAssertEqual(chat.superview.subviews, [chat.below, chat.view, picture, chat.above])
        XCTAssertEqual(picture.frame, chat.view.frame)
        XCTAssertFalse(picture.isUserInteractionEnabled)
        XCTAssertEqual(standIn?.size, CGSize(width: 375.0, height: 792.0))
    }

    func testRemovingGivesTheViewBack() {
        let chat = self.makeChat()
        let picture = UIView()
        let standIn = ViewStandIn(for: chat.view, picture: { _ in picture })
        standIn?.remove()
        XCTAssertFalse(chat.view.isHidden)
        XCTAssertNil(picture.superview)
        XCTAssertEqual(chat.superview.subviews, [chat.below, chat.view, chat.above])
        // (Twice is harmless: the view stays given back.)
        standIn?.remove()
        XCTAssertFalse(chat.view.isHidden)
    }

    func testNoStandInWithoutASuperview() {
        let view = UIView()
        XCTAssertNil(ViewStandIn(for: view, picture: { _ in UIView() }))
        XCTAssertFalse(view.isHidden)
    }

    func testNoStandInWithoutAPicture() {
        let chat = self.makeChat()
        XCTAssertNil(ViewStandIn(for: chat.view, picture: { _ in nil }))
        XCTAssertFalse(chat.view.isHidden)
        XCTAssertEqual(chat.superview.subviews, [chat.below, chat.view, chat.above])
    }

    func testAViewHiddenAlreadyIsLeftAlone() {
        // (Hidden by someone else: no picture of nothing, and no showing it again later.)
        let chat = self.makeChat()
        chat.view.isHidden = true
        XCTAssertNil(ViewStandIn(for: chat.view, picture: { _ in UIView() }))
        XCTAssertTrue(chat.view.isHidden)
    }
}
