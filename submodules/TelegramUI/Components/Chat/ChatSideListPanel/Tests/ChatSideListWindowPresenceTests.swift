import XCTest
import UIKit
@testable import ChatSideListPanel

/// The closed side list is laid out past the chat's right edge. In the window there, its rows count as visible and
/// their animated emoji keep playing, so it stays out of the window until it comes out.
final class ChatSideListWindowPresenceTests: XCTestCase {
    private func makePresence() -> (container: UIView, content: UIView, presence: ChatSideListWindowPresence) {
        let container = UIView()
        let content = UIView()
        return (container, content, ChatSideListWindowPresence(container: container, content: content))
    }

    func testListLaidOutClosedStaysOutOfTheContainer() {
        let (_, content, presence) = self.makePresence()
        presence.willMove(openFraction: 0.0)
        presence.moveCompleted()
        XCTAssertNil(content.superview)
    }

    func testOpeningAddsTheListBeforeItMoves() {
        let (container, content, presence) = self.makePresence()
        presence.willMove(openFraction: 0.0)
        presence.moveCompleted()
        presence.willMove(openFraction: 0.05)
        XCTAssertTrue(content.superview === container)
    }

    func testClosedListLeavesOnceTheSlideHasFinished() {
        let (container, content, presence) = self.makePresence()
        presence.willMove(openFraction: 1.0)
        presence.moveCompleted()
        XCTAssertTrue(content.superview === container)

        presence.willMove(openFraction: 0.0)
        presence.moveCompleted()
        XCTAssertNil(content.superview)
    }

    func testClosingListStaysWhileItSlidesOut() {
        let (container, content, presence) = self.makePresence()
        presence.willMove(openFraction: 1.0)
        presence.moveCompleted()

        // A layout pass at the closed position while the close still slides: its transition completes at once, as
        // the frame is already the closed one, but the list is still on screen.
        presence.willMove(openFraction: 0.0)
        container.layer.add(CABasicAnimation(keyPath: "position"), forKey: "position")
        presence.moveCompleted()
        XCTAssertTrue(content.superview === container)

        container.layer.removeAnimation(forKey: "position")
        container.layer.add(CABasicAnimation(keyPath: "bounds"), forKey: "bounds")
        presence.moveCompleted()
        XCTAssertTrue(content.superview === container)

        container.layer.removeAllAnimations()
        presence.moveCompleted()
        XCTAssertNil(content.superview)
    }

    func testListOpenedAgainBeforeTheCloseFinishedStays() {
        let (container, content, presence) = self.makePresence()
        presence.willMove(openFraction: 1.0)
        presence.moveCompleted()
        presence.willMove(openFraction: 0.0)
        presence.willMove(openFraction: 0.4)
        // The close's completion, interrupted by the new move.
        presence.moveCompleted()
        XCTAssertTrue(content.superview === container)
    }
}
