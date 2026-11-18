import XCTest
@testable import StoryContainerScreen

// iPhone Duo folded portrait (466x678, safe insets right 84): the stories keep to the band x 0..382, and a touch in
// the strip beside it fell through the viewer to the chat list behind it, opening chats (#258).
final class StoryViewerSideStripTests: XCTestCase {
    private let bounds = CGRect(x: 0.0, y: 0.0, width: 466.0, height: 678.0)
    private let band = CGRect(x: 0.0, y: 0.0, width: 382.0, height: 678.0)

    func testTouchInRightStripIsTakenByViewer() {
        XCTAssertTrue(storyViewerSideStripTakesTouch(point: CGPoint(x: 424.0, y: 400.0), bounds: self.bounds, band: self.band))
        // Under the status corner block, above the strip's lower part.
        XCTAssertTrue(storyViewerSideStripTakesTouch(point: CGPoint(x: 424.0, y: 60.0), bounds: self.bounds, band: self.band))
        XCTAssertTrue(storyViewerSideStripTakesTouch(point: CGPoint(x: 382.0, y: 400.0), bounds: self.bounds, band: self.band))
    }

    func testTouchInLeftStripIsTakenByViewer() {
        // Folded landscape-right: the strip is on the left.
        let bounds = CGRect(x: 0.0, y: 0.0, width: 678.0, height: 466.0)
        let band = CGRect(x: 84.0, y: 0.0, width: 594.0, height: 466.0)
        XCTAssertTrue(storyViewerSideStripTakesTouch(point: CGPoint(x: 40.0, y: 200.0), bounds: bounds, band: band))
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 84.0, y: 200.0), bounds: bounds, band: band))
    }

    // Inside the band the story's own views decide, as on other phones.
    func testTouchInBandIsLeftToStory() {
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 200.0, y: 400.0), bounds: self.bounds, band: self.band))
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 381.5, y: 400.0), bounds: self.bounds, band: self.band))
    }

    // No band (other phones, the card layout): nothing changes.
    func testWithoutBandNothingIsTaken() {
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 424.0, y: 400.0), bounds: self.bounds, band: nil))
    }

    func testTouchOutsideViewerIsNotTaken() {
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 470.0, y: 400.0), bounds: self.bounds, band: self.band))
        XCTAssertFalse(storyViewerSideStripTakesTouch(point: CGPoint(x: 424.0, y: -1.0), bounds: self.bounds, band: self.band))
    }
}
