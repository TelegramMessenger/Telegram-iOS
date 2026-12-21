import XCTest
@testable import DualVideoMessageCamera

/// The circle pouring out of the chat's button lands a hair past its place and comes back of itself, before the reveal
/// ends — not held above its place to the end and snapped down then. (Its top's way, in "slides": 1 is its place; on a
/// 402×874 phone a slide is about 700 pt, the button's middle to the top of the preview's canvas.)
final class GenieRevealLandingTests: XCTestCase {
    private let pointsPerSlide: Float = 700.0

    private func path(_ progress: Float) -> (slide: Float, curve: Float, twist: Float, squash: Float, speed: Float) {
        if #available(iOS 17.0, *) {
            return GenieRevealView.revealShape(progress)
        }
        return (1.0, 0.0, 0.0, 0.0, 0.0)
    }

    private func skipBelow17() throws {
        guard #available(iOS 17.0, *) else {
            throw XCTSkip("The screen needs iOS 17")
        }
    }

    func testItComesOutAsItAlwaysDidUntilItReachesItsPlace() throws {
        try self.skipBelow17()
        // Its top's spring (0.46 s, damping 0.84) up to where it first reaches its place.
        let expected: [(Float, Float)] = [(0.1, 0.15891), (0.3, 0.67248), (0.5, 0.93136), (0.65, 0.99297)]
        for (progress, slide) in expected {
            XCTAssertEqual(self.path(progress).slide, slide, accuracy: 0.0001, "at \(progress)")
        }
    }

    func testItLandsAHairPastItsPlace() throws {
        try self.skipBelow17()
        var highest: Float = 0.0
        for step in 0 ... 1000 {
            highest = max(highest, self.path(Float(step) / 1000.0).slide)
        }
        let past = (highest - 1.0) * self.pointsPerSlide
        XCTAssertGreaterThan(past, 0.5, "it lands with its momentum, a little past its place")
        XCTAssertLessThan(past, 2.5, "a hair past, not a bounce")
    }

    func testItIsBackInPlaceBeforeTheEnd() throws {
        try self.skipBelow17()
        // The last tenth (50 ms) is no landing of its own: what is left of it is under a fifth of a point.
        for step in 900 ... 1000 {
            let progress = Float(step) / 1000.0
            XCTAssertLessThan(abs(self.path(progress).slide - 1.0) * self.pointsPerSlide, 0.2, "at \(progress)")
        }
    }

    func testItEndsExactlyInPlace() throws {
        try self.skipBelow17()
        let end = self.path(1.0)
        XCTAssertEqual(end.slide, 1.0)
        XCTAssertEqual(end.curve, 0.0)
        XCTAssertEqual(end.twist, 0.0)
        XCTAssertEqual(end.squash, 0.0)
        XCTAssertEqual(end.speed, 0.0)
    }

    func testItsSpeedIsHowFastItMoves() throws {
        try self.skipBelow17()
        // A reveal turned back carries on with it: slides per second, as drawn.
        let duration = Float(0.5)
        let h: Float = 0.0005
        for progress: Float in [0.2, 0.5, 0.68, 0.7, 0.72, 0.75, 0.8, 0.85] {
            let measured = (self.path(progress + h).slide - self.path(progress - h).slide) / (2.0 * h * duration)
            XCTAssertEqual(self.path(progress).speed, measured, accuracy: 0.01, "at \(progress)")
        }
    }
}
