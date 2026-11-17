import XCTest
@testable import StoryContainerScreen

// iPad Air 11" landscape (1180x820): the story is a 376pt card in the centre, with the backdrop left and right of it.
// A swipe down there did nothing, as only the story's own views had the dismiss pan (#269).
final class StoryViewerSideAreaTests: XCTestCase {
    private let storyFrame = CGRect(x: 402.0, y: 45.0, width: 376.0, height: 730.0)

    func testTouchLeftOfCardIsInSideArea() {
        XCTAssertTrue(storyViewerCardSideAreaContains(point: CGPoint(x: 200.0, y: 400.0), storyFrame: self.storyFrame))
        XCTAssertTrue(storyViewerCardSideAreaContains(point: CGPoint(x: 401.5, y: 400.0), storyFrame: self.storyFrame))
    }

    func testTouchRightOfCardIsInSideArea() {
        XCTAssertTrue(storyViewerCardSideAreaContains(point: CGPoint(x: 1000.0, y: 400.0), storyFrame: self.storyFrame))
        // Beside the card's top and bottom too: the side area is the full height of the screen.
        XCTAssertTrue(storyViewerCardSideAreaContains(point: CGPoint(x: 1000.0, y: 10.0), storyFrame: self.storyFrame))
        XCTAssertTrue(storyViewerCardSideAreaContains(point: CGPoint(x: 1000.0, y: 810.0), storyFrame: self.storyFrame))
    }

    // On the card, and above or below it, the story's own views take the touch (and their dismiss pan).
    func testTouchOnCardOrInItsColumnIsLeftToStory() {
        XCTAssertFalse(storyViewerCardSideAreaContains(point: CGPoint(x: 590.0, y: 400.0), storyFrame: self.storyFrame))
        XCTAssertFalse(storyViewerCardSideAreaContains(point: CGPoint(x: 402.0, y: 400.0), storyFrame: self.storyFrame))
        XCTAssertFalse(storyViewerCardSideAreaContains(point: CGPoint(x: 778.0, y: 400.0), storyFrame: self.storyFrame))
        XCTAssertFalse(storyViewerCardSideAreaContains(point: CGPoint(x: 590.0, y: 20.0), storyFrame: self.storyFrame))
        XCTAssertFalse(storyViewerCardSideAreaContains(point: CGPoint(x: 590.0, y: 800.0), storyFrame: self.storyFrame))
    }
}
