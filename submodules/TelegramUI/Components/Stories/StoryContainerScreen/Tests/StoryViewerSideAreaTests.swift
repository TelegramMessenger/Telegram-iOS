import XCTest
import UIKit
@testable import StoryContainerScreen

// iPad Air 11" landscape (1180x820): the story is a 376pt card in the centre, with the backdrop left and right of it.
// A swipe down there did nothing, as only the story's own views had the dismiss pan (#269).
final class StoryViewerSideAreaTests: XCTestCase {
    private let storyFrame = CGRect(x: 402.0, y: 45.0, width: 376.0, height: 730.0)

    func testTouchLeftOfCardIsInSideArea() {
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 200.0, y: 400.0), story: self.storyFrame))
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 401.5, y: 400.0), story: self.storyFrame))
    }

    func testTouchRightOfCardIsInSideArea() {
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 1000.0, y: 400.0), story: self.storyFrame))
        // From the card's right edge on, as `CGRect.contains` leaves it out of the card and as the Duo strip starts (#258).
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 778.0, y: 400.0), story: self.storyFrame))
        // Beside the card's top and bottom too: the side area is the full height of the screen.
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 1000.0, y: 10.0), story: self.storyFrame))
        XCTAssertTrue(storyViewerSideAreaContains(point: CGPoint(x: 1000.0, y: 810.0), story: self.storyFrame))
    }

    // On the card, and above or below it, the story's own views take the touch (and their dismiss pan).
    func testTouchOnCardOrInItsColumnIsLeftToStory() {
        XCTAssertFalse(storyViewerSideAreaContains(point: CGPoint(x: 590.0, y: 400.0), story: self.storyFrame))
        XCTAssertFalse(storyViewerSideAreaContains(point: CGPoint(x: 402.0, y: 400.0), story: self.storyFrame))
        XCTAssertFalse(storyViewerSideAreaContains(point: CGPoint(x: 777.5, y: 400.0), story: self.storyFrame))
        XCTAssertFalse(storyViewerSideAreaContains(point: CGPoint(x: 590.0, y: 20.0), story: self.storyFrame))
        XCTAssertFalse(storyViewerSideAreaContains(point: CGPoint(x: 590.0, y: 800.0), story: self.storyFrame))
    }

    // One finger drives the dismiss pan at a time: a swipe beside the card does not start while a finger on the story
    // drags it, nor a swipe on the story while one beside the card does.
    func testPanDoesNotStartWhileAnotherViewsPanDrives() {
        let story = UIView()
        let backdrop = UIView()
        for state: UIGestureRecognizer.State in [.began, .changed] {
            XCTAssertTrue(storyViewerDismissPanIsDrivenElsewhere(driverView: story, driverState: state, view: backdrop))
            XCTAssertTrue(storyViewerDismissPanIsDrivenElsewhere(driverView: backdrop, driverState: state, view: story))
        }
    }

    // The recognizer that drives is never refused, as a refusal fails it in the middle of its drag: a second finger on
    // the story while the story's own pan drives gets the answer it had before #269, so a phone without the backdrop or
    // the strip keeps its behaviour, and the same for a second finger beside the card while the pan there drives.
    func testDrivingRecognizerIsNotRefused() {
        let story = UIView()
        let backdrop = UIView()
        for state: UIGestureRecognizer.State in [.began, .changed] {
            XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: story, driverState: state, view: story))
            XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: backdrop, driverState: state, view: backdrop))
        }
    }

    // A pan that has ended (or failed without telling the story) refuses nothing, so a later swipe anywhere starts.
    func testNoPanDrivingRefusesNothing() {
        let story = UIView()
        let backdrop = UIView()
        XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: nil, driverState: .possible, view: story))
        XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: nil, driverState: .possible, view: backdrop))
        for state: UIGestureRecognizer.State in [.possible, .ended, .cancelled, .failed] {
            XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: story, driverState: state, view: backdrop))
            XCTAssertFalse(storyViewerDismissPanIsDrivenElsewhere(driverView: backdrop, driverState: state, view: story))
        }
    }
}
