import XCTest
import UIKit
@testable import Display

/// What a touch over content with horizontal gestures of its own leaves a transition recognizer. The same rule serves the
/// navigation back swipe and every pager, so the default (`centerDirectionsYield: false`) is pinned case by case; the flag
/// only changes a recognizer with centre directions and no edge direction over `.some` content (News's pager: Added's
/// `.rightCenter`, For you's `.leftCenter`, over a message widget's slider or a playing round video).
final class InteractiveTransitionDirectionsTests: XCTestCase {
    private typealias Directions = InteractiveTransitionGestureRecognizerDirections

    private let all: [Directions] = [[.rightCenter], [.leftCenter], [.leftCenter, .rightCenter], .left, .right, [.rightEdge], [.leftEdge], [.down], [.down, .leftCenter]]

    // MARK: - The default

    func test_freeContent_keepsEveryDirection() {
        for directions in self.all {
            XCTAssertEqual(interactiveTransitionDirections(directions, over: .none, centerDirectionsYield: false), directions)
            XCTAssertEqual(interactiveTransitionDirections(directions, over: .none, centerDirectionsYield: true), directions)
        }
    }

    func test_strictContent_failsEverythingButDown() {
        XCTAssertEqual(interactiveTransitionDirections(.right, over: .strict, centerDirectionsYield: false), [])
        XCTAssertEqual(interactiveTransitionDirections([.rightCenter], over: .strict, centerDirectionsYield: false), [])
        XCTAssertEqual(interactiveTransitionDirections([.down], over: .strict, centerDirectionsYield: false), [.down])
        XCTAssertEqual(interactiveTransitionDirections([.down, .leftCenter], over: .strict, centerDirectionsYield: false), [.down, .leftCenter])
    }

    // The back swipe (`.right`): the edge stays, the centre gives way.
    func test_someContent_withAnEdge_dropsTheCentre() {
        XCTAssertEqual(interactiveTransitionDirections(.right, over: .some, centerDirectionsYield: false), [.rightEdge])
        XCTAssertEqual(interactiveTransitionDirections(.left, over: .some, centerDirectionsYield: false), [.leftEdge])
        XCTAssertEqual(interactiveTransitionDirections([.leftEdge, .rightCenter], over: .some, centerDirectionsYield: false), [.leftEdge])
    }

    // Without an edge direction the centre directions stay: such a recognizer takes the drag from the content.
    func test_someContent_withoutAnEdge_keepsTheCentreByDefault() {
        XCTAssertEqual(interactiveTransitionDirections([.rightCenter], over: .some, centerDirectionsYield: false), [.rightCenter])
        XCTAssertEqual(interactiveTransitionDirections([.leftCenter], over: .some, centerDirectionsYield: false), [.leftCenter])
        XCTAssertEqual(interactiveTransitionDirections([.leftCenter, .rightCenter], over: .some, centerDirectionsYield: false), [.leftCenter, .rightCenter])
    }

    func test_someContent_neverNarrowsDown() {
        XCTAssertEqual(interactiveTransitionDirections([.down], over: .some, centerDirectionsYield: false), [.down])
        XCTAssertEqual(interactiveTransitionDirections([.down, .leftCenter], over: .some, centerDirectionsYield: false), [.down, .leftCenter])
        XCTAssertEqual(interactiveTransitionDirections([.down, .leftCenter], over: .some, centerDirectionsYield: true), [.down, .leftCenter])
    }

    // MARK: - The centre yields (News's pager)

    // Added pages back with `.rightCenter`: over a widget's slider the drag is the slider's.
    func test_yieldingCentre_givesWayWithoutAnEdge() {
        XCTAssertEqual(interactiveTransitionDirections([.rightCenter], over: .some, centerDirectionsYield: true), [])
        XCTAssertEqual(interactiveTransitionDirections([.leftCenter], over: .some, centerDirectionsYield: true), [])
        XCTAssertEqual(interactiveTransitionDirections([.leftCenter, .rightCenter], over: .some, centerDirectionsYield: true), [])
    }

    // With an edge direction the flag changes nothing.
    func test_yieldingCentre_withAnEdge_isTheDefault() {
        XCTAssertEqual(interactiveTransitionDirections(.right, over: .some, centerDirectionsYield: true), [.rightEdge])
        XCTAssertEqual(interactiveTransitionDirections(.left, over: .some, centerDirectionsYield: true), [.leftEdge])
        XCTAssertEqual(interactiveTransitionDirections(.right, over: .strict, centerDirectionsYield: true), [])
    }
}
