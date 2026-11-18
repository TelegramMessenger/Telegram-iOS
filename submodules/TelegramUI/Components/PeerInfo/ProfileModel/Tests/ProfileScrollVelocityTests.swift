import XCTest
import CoreGraphics
@testable import ProfileModel

/// The page's own velocity sampler (the hand-off to a pinned tab), replacing UIKit's private `_verticalVelocity`.
final class ProfileScrollVelocityTests: XCTestCase {
    func test_velocityIsTheLastFramesSlope() {
        var velocity = ProfileScrollVelocity()
        velocity.note(offset: 0.0, time: 0.0)
        velocity.note(offset: 10.0, time: 0.016)
        velocity.note(offset: 30.0, time: 0.032)
        XCTAssertEqual(velocity.current, 1.25, accuracy: 1e-9)
        XCTAssertEqual(velocity.previous, 0.625, accuracy: 1e-9)
    }

    func test_aRepeatedTimestampIsIgnored() {
        var velocity = ProfileScrollVelocity()
        velocity.note(offset: 0.0, time: 0.0)
        velocity.note(offset: 10.0, time: 0.016)
        velocity.note(offset: 50.0, time: 0.016)
        XCTAssertEqual(velocity.current, 0.625, accuracy: 1e-9)
    }

    /// The hand-off to a pinned tab that is not on the scroll chain (the motion spec, section 3): the flight's exact speed
    /// where it meets the pin's stopping edge (`ScrollFlight.stopArrival`, points per second), in the points per
    /// millisecond `_verticalVelocity` gave; the sampled frames' only for a motion that has none (`.stepped`).
    func test_theHandOffTakesTheFlightsArrivalSpeed() {
        XCTAssertEqual(profileTabHandOffVelocity(arrival: 1500.0, sampled: 0.4), 1.5, accuracy: 1e-12)
        XCTAssertEqual(profileTabHandOffVelocity(arrival: nil, sampled: 0.4), 0.4, accuracy: 1e-12)
    }

    func test_resetForgets() {
        var velocity = ProfileScrollVelocity()
        velocity.note(offset: 0.0, time: 0.0)
        velocity.note(offset: 10.0, time: 0.016)
        velocity.reset()
        XCTAssertEqual(velocity.current, 0.0)
        XCTAssertEqual(velocity.previous, 0.0)
    }

    func test_accessibilityPageStep() {
        XCTAssertEqual(profileAccessibilityPageTarget(offset: 100.0, scrollsDown: true, viewportHeight: 874.0, maxOffset: 551.0), 551.0)
        XCTAssertEqual(profileAccessibilityPageTarget(offset: 100.0, scrollsDown: false, viewportHeight: 874.0, maxOffset: 551.0), 0.0)
        XCTAssertNil(profileAccessibilityPageTarget(offset: 551.0, scrollsDown: true, viewportHeight: 874.0, maxOffset: 551.0))
    }

    /// VoiceOver's focus on an element outside the page's uncovered band (below the bar, above the keyboard and home
    /// indicator) scrolls the page by the least that brings it in, as a `UIScrollView` did for its descendants.
    private func reveal(_ minY: CGFloat, _ maxY: CGFloat, offset: CGFloat) -> CGFloat? {
        return profileAccessibilityRevealOffset(elementMinY: minY, elementMaxY: maxY, offset: offset, viewportHeight: 874.0, topInset: 100.0, bottomInset: 34.0, maxOffset: 1200.0)
    }

    func test_accessibilityRevealLeavesAVisibleElement() {
        XCTAssertNil(self.reveal(400.0, 460.0, offset: 0.0))
        XCTAssertNil(self.reveal(100.0, 840.0, offset: 0.0), "exactly the band")
    }

    func test_accessibilityRevealBringsUpAnElementBelowTheBand() {
        XCTAssertEqual(self.reveal(900.0, 964.0, offset: 0.0) ?? .nan, 124.0, accuracy: 1e-9, "its bottom on the band's")
    }

    func test_accessibilityRevealBringsDownAnElementUnderTheBar() {
        XCTAssertEqual(self.reveal(350.0, 400.0, offset: 300.0) ?? .nan, 250.0, accuracy: 1e-9, "its top on the band's")
    }

    func test_accessibilityRevealShowsATallElementsTop() {
        XCTAssertEqual(self.reveal(1000.0, 2000.0, offset: 0.0) ?? .nan, 900.0, accuracy: 1e-9)
    }

    func test_accessibilityRevealStaysOnThePage() {
        XCTAssertEqual(self.reveal(20.0, 60.0, offset: 300.0) ?? .nan, 0.0, accuracy: 1e-9, "never above the top")
        XCTAssertEqual(self.reveal(2100.0, 2160.0, offset: 0.0) ?? .nan, 1200.0, accuracy: 1e-9, "never past the end")
        XCTAssertNil(self.reveal(20.0, 60.0, offset: 0.0), "already as far as it goes")
    }
}
