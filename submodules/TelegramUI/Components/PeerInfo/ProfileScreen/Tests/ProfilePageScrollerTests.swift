import XCTest
import UIKit
@testable import CoreList

/// The profile page's scroll facade on CoreList's engine, driven through the engine's gesture seam (`applyPanUpdate`):
/// offset writes during a drag, the switch/slider rule, VoiceOver's focus.
final class ProfilePageScrollerTests: XCTestCase {
    private func makeScroller(contentHeight: CGFloat = 2000.0) -> ProfilePageScroller {
        let scroller = ProfilePageScroller(frame: CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0))
        scroller.contentHeight = contentHeight
        return scroller
    }

    private func drag(_ scroller: ProfilePageScroller, _ state: UIGestureRecognizer.State, _ translation: CGFloat) {
        scroller.engine.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: .zero, forced: false, isIndirect: false)
    }

    // MARK: Offset writes during a drag (a relayout, the loan's hold, the media-only page's hold)

    func testAnOffsetWrittenDuringADragMovesTheDragThere() {
        let scroller = self.makeScroller()
        scroller.setOffset(100.0, notifies: false)
        self.drag(scroller, .began, 0.0)
        self.drag(scroller, .changed, -50.0)
        XCTAssertEqual(scroller.offset, 150.0, accuracy: 1e-9)
        scroller.setOffset(300.0, notifies: false)
        XCTAssertEqual(scroller.offset, 300.0, accuracy: 1e-9)
        self.drag(scroller, .changed, -70.0)
        XCTAssertEqual(scroller.offset, 320.0, accuracy: 1e-9, "the finger's next 20 pt, from where the page was put")
        XCTAssertEqual(scroller.proposedDragOffset ?? .nan, 320.0, accuracy: 1e-9, "still a drag, for the pull")
        self.drag(scroller, .ended, -70.0)
    }

    func testAHaltDuringADragKeepsTheDrag() {
        let scroller = self.makeScroller()
        scroller.setOffset(100.0, notifies: false)
        self.drag(scroller, .began, 0.0)
        self.drag(scroller, .changed, -50.0)
        scroller.haltMotion()
        self.drag(scroller, .changed, -70.0)
        XCTAssertEqual(scroller.offset, 170.0, accuracy: 1e-9)
        XCTAssertNotNil(scroller.proposedDragOffset)
        self.drag(scroller, .ended, -70.0)
    }

    // MARK: The end edge: stops where tabs are pinned there, bounces where the page ends (2026-11-20)

    /// The flight a deceleration from 100 pt above the end plays, fast enough to reach it.
    private func flightToTheEnd(_ scroller: ProfilePageScroller) -> ScrollFlight? {
        var flight: ScrollFlight?
        scroller.onFlightChanged = { value in
            if let value {
                flight = value
            }
        }
        scroller.setOffset(scroller.maxOffset - 100.0, notifies: false)
        scroller.play(.deceleration(velocity: 3000.0))
        return flight
    }

    func testAFlingIntoTheEndStopsThereByDefault() {
        let scroller = self.makeScroller()
        let flight = self.flightToTheEnd(scroller)
        XCTAssertNotNil(flight, "a keyframe flight")
        XCTAssertNotNil(flight?.stopArrival, "a stopping end edge (tabs pinned there)")
    }

    func testAFlingIntoTheEndBouncesWhereThePageEnds() {
        let scroller = self.makeScroller()
        scroller.bouncesAtEnd = true
        let flight = self.flightToTheEnd(scroller)
        XCTAssertNotNil(flight, "a keyframe flight")
        XCTAssertNil(flight?.stopArrival, "no dead stop")
        XCTAssertNotNil(flight?.edgeArrival, "it reaches the end and bounces back onto it")
    }

    func testAFlingIntoTheTopBouncesWhereThePageHasNoPull() {
        // The edit page: no pull owns the top, so a fling up into it bounces as a `UIScrollView`'s does.
        let scroller = self.makeScroller()
        scroller.bouncesAtTop = true
        var flight: ScrollFlight?
        scroller.onFlightChanged = { value in
            if let value {
                flight = value
            }
        }
        scroller.setOffset(100.0, notifies: false)
        scroller.play(.deceleration(velocity: -3000.0))
        XCTAssertNotNil(flight, "a keyframe flight")
        XCTAssertNil(flight?.stopArrival, "no dead stop")
        XCTAssertNotNil(flight?.edgeArrival, "it reaches the top and bounces back onto it")
    }

    func testAFlingIntoTheTopStopsThereByDefault() {
        let scroller = self.makeScroller()
        var flight: ScrollFlight?
        scroller.onFlightChanged = { value in
            if let value {
                flight = value
            }
        }
        scroller.setOffset(100.0, notifies: false)
        scroller.play(.deceleration(velocity: -3000.0))
        XCTAssertNotNil(flight?.stopArrival, "the pull owns the top: a stopping edge")
    }

    // MARK: A drag that starts on a switch or a slider is theirs

    func testADragStartingOnASwitchIsTheSwitchs() {
        let scroller = self.makeScroller()
        let toggle = UISwitch()
        toggle.frame = CGRect(origin: CGPoint(x: 320.0, y: 200.0), size: toggle.intrinsicContentSize)
        scroller.contentView.addSubview(toggle)
        XCTAssertTrue(scroller.refusesPan(startingAt: CGPoint(x: toggle.frame.midX, y: toggle.frame.midY)), "a switch at rest: it tracks through its own recognizers")
    }

    func testADragStartingOnASliderIsTheSliders() {
        let scroller = self.makeScroller()
        let slider = UISlider(frame: CGRect(x: 20.0, y: 300.0, width: 300.0, height: 30.0))
        scroller.contentView.addSubview(slider)
        XCTAssertTrue(scroller.refusesPan(startingAt: CGPoint(x: 100.0, y: 315.0)))
    }

    /// A touch that caught the moving page was taken from the switch (the page's hit test gave it to the content): its
    /// drag scrolls the page.
    func testADragOnASwitchOfMovingContentScrollsThePage() {
        let scroller = self.makeScroller()
        let toggle = UISwitch()
        toggle.frame = CGRect(origin: CGPoint(x: 320.0, y: 200.0), size: toggle.intrinsicContentSize)
        scroller.contentView.addSubview(toggle)
        scroller.play(.spring(target: 300.0, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: 0.0))
        XCTAssertTrue(scroller.isMoving)
        scroller.engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(scroller.refusesPan(startingAt: CGPoint(x: toggle.frame.midX, y: toggle.frame.midY)))
    }

    func testADragStartingOnAButtonOrBesideASwitchScrolls() {
        let scroller = self.makeScroller()
        let button = UIButton(type: .system)
        button.frame = CGRect(x: 20.0, y: 100.0, width: 80.0, height: 44.0)
        scroller.contentView.addSubview(button)
        let toggle = UISwitch()
        toggle.frame = CGRect(origin: CGPoint(x: 320.0, y: 200.0), size: toggle.intrinsicContentSize)
        scroller.contentView.addSubview(toggle)
        XCTAssertFalse(scroller.refusesPan(startingAt: CGPoint(x: 60.0, y: 122.0)))
        XCTAssertFalse(scroller.refusesPan(startingAt: CGPoint(x: 100.0, y: 215.0)))
    }

    // MARK: VoiceOver's focus (a `UIScrollView` scrolled a focused descendant into view; the page is not one)

    private func focus(_ element: Any) {
        NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil, userInfo: [UIAccessibility.focusedElementUserInfoKey: element])
    }

    private func makeAccessibleScroller() -> ProfilePageScroller {
        let scroller = self.makeScroller()
        scroller.accessibilityVisibleInsets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 34.0, right: 0.0)
        return scroller
    }

    func testVoiceOverFocusBelowTheBandScrollsThePage() {
        let scroller = self.makeAccessibleScroller()
        let row = UIView(frame: CGRect(x: 0.0, y: 1000.0, width: 393.0, height: 60.0))
        scroller.contentView.addSubview(row)
        self.focus(row)
        XCTAssertEqual(scroller.offset, 242.0, accuracy: 1e-9, "its bottom on the band's: 1060 − (852 − 34)")
    }

    func testVoiceOverFocusOnAnElementOfAViewInThePageScrollsIt() {
        let scroller = self.makeAccessibleScroller()
        let card = UIView(frame: CGRect(x: 0.0, y: 900.0, width: 393.0, height: 200.0))
        scroller.contentView.addSubview(card)
        let element = UIAccessibilityElement(accessibilityContainer: card)
        element.accessibilityFrameInContainerSpace = CGRect(x: 0.0, y: 100.0, width: 393.0, height: 60.0)
        self.focus(element)
        XCTAssertEqual(scroller.offset, 242.0, accuracy: 1e-9)
    }

    func testVoiceOverFocusInsideTheBandLeavesThePage() {
        let scroller = self.makeAccessibleScroller()
        let row = UIView(frame: CGRect(x: 0.0, y: 400.0, width: 393.0, height: 60.0))
        scroller.contentView.addSubview(row)
        self.focus(row)
        XCTAssertEqual(scroller.offset, 0.0)
    }

    /// Focus in the tabs' panes goes to the host (the page pins, as `ensurePaneRectVisible` does: most panes have no
    /// such hook of their own), with the element's frame in the scroller's coordinates; focus outside the page is not
    /// the page's.
    func testVoiceOverFocusInTheTabsAsksThePageToPin() {
        let scroller = self.makeAccessibleScroller()
        let panes = UIView(frame: CGRect(x: 0.0, y: 600.0, width: 393.0, height: 1400.0))
        scroller.contentView.addSubview(panes)
        scroller.accessibilityPaneView = panes
        var paneFocus: [CGRect] = []
        scroller.onAccessibilityFocusInPanes = { paneFocus.append($0) }
        let paneRow = UIView(frame: CGRect(x: 0.0, y: 900.0, width: 393.0, height: 60.0))
        panes.addSubview(paneRow)
        scroller.setOffset(200.0)
        self.focus(paneRow)
        XCTAssertEqual(paneFocus, [CGRect(x: 0.0, y: 1300.0, width: 393.0, height: 60.0)], "in the scroller's coordinates: content 1500 less the offset")
        XCTAssertEqual(scroller.offset, 200.0, "the host pins; the band rule leaves it")
        let elsewhere = UIView(frame: CGRect(x: 0.0, y: 1500.0, width: 393.0, height: 60.0))
        self.focus(elsewhere)
        XCTAssertEqual(scroller.offset, 200.0)
        XCTAssertEqual(paneFocus.count, 1)
    }

    /// A page that holds still (the media-only page, the Saved tab's holds) is not scrolled by VoiceOver's focus.
    func testVoiceOverFocusLeavesAPageThatCannotScroll() {
        let scroller = self.makeAccessibleScroller()
        scroller.isScrollEnabled = false
        let row = UIView(frame: CGRect(x: 0.0, y: 1000.0, width: 393.0, height: 60.0))
        scroller.contentView.addSubview(row)
        let panes = UIView(frame: CGRect(x: 0.0, y: 1200.0, width: 393.0, height: 800.0))
        scroller.contentView.addSubview(panes)
        scroller.accessibilityPaneView = panes
        var paneFocus = 0
        scroller.onAccessibilityFocusInPanes = { _ in paneFocus += 1 }
        let paneRow = UIView(frame: CGRect(x: 0.0, y: 100.0, width: 393.0, height: 60.0))
        panes.addSubview(paneRow)
        self.focus(row)
        self.focus(paneRow)
        XCTAssertEqual(scroller.offset, 0.0)
        XCTAssertEqual(paneFocus, 0)
    }
}
