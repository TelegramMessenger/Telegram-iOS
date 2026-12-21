import XCTest
import CoreGraphics
import DualRoundVideoModel

/// The chat's playback overlay on a dual message (Telegram's round video ring: progress, seek track and handle) keeps
/// as far inside the message's shape as it keeps inside a plain round video's circle.
final class DualRoundVideoStatusRingTests: XCTestCase {
    private let square = CGRect(x: 10.0, y: 20.0, width: 379.0, height: 379.0)
    /// The paused ring's distance from a 379 pt circle's edge (`InstantVideoRadialStatusNode`: half its 5 pt line,
    /// 4 pt, 18 pt).
    private let inset: CGFloat = 24.5

    private var center: CGPoint {
        return CGPoint(x: self.square.midX, y: self.square.midY)
    }

    private func layout(_ shape: DualRoundVideoShape) -> DualRoundVideoLayout {
        let animator = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        animator.setShape(shape, animated: false, at: 0.0)
        return animator.layout(at: 1.0)
    }

    func testOnACircleItIsTheCircleRing() throws {
        // Clockwise from 12 o'clock, `inset` inside the circle: the arc a plain round video draws.
        let points = self.layout(.circle).statusRing(in: self.square, inset: self.inset, from: 0.0, through: 0.25)
        let radius = self.square.width / 2.0 - self.inset
        for point in points {
            XCTAssertEqual(hypot(point.x - self.center.x, point.y - self.center.y), radius, accuracy: 0.01)
        }
        let first = try XCTUnwrap(points.first)
        let last = try XCTUnwrap(points.last)
        XCTAssertEqual(first.x, self.center.x, accuracy: 0.01)
        XCTAssertEqual(first.y, self.center.y - radius, accuracy: 0.01)
        XCTAssertEqual(last.x, self.center.x + radius, accuracy: 0.01)
        XCTAssertEqual(last.y, self.center.y, accuracy: 0.01)
    }

    func testOnAShapeItKeepsItsDistanceInsideTheOutline() {
        let angles = (0 ..< 4096).map { 2.0 * Double.pi * Double($0) / 4096.0 }
        for shape in [DualRoundVideoShape.heart, .hexagon, .squircle] {
            let layout = self.layout(shape)
            let silhouette = layout.silhouette(in: self.square)
            let outline = shape.profile.outlinePoints(center: self.center, radius: self.square.width / 2.0, offset: 0.0, angles: angles)
            let ring = layout.statusRing(in: self.square, inset: self.inset, from: 0.0, through: 1.0)
            var keptDistance = 0
            for point in ring {
                XCTAssertTrue(silhouette.contains(point), "\(shape): \(point) is outside the shape")
                let distance = outline.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? 0.0
                // Never closer than the circle's ring keeps to its circle; farther only where a bulge tighter than the
                // distance is rounded off first (the heart's tip).
                XCTAssertGreaterThan(distance, self.inset - 0.5, "\(shape): \(point) is too close to the edge")
                if abs(distance - self.inset) < 0.5 {
                    keptDistance += 1
                }
            }
            XCTAssertGreaterThan(Double(keptDistance), 0.8 * Double(ring.count), "\(shape): the ring does not follow the outline")
        }
    }

    func testTheHeartsCleftPushesTheRingDown() throws {
        // The circle's ring would cross the heart's cleft at 12 o'clock, over the chat.
        let circleTop = try XCTUnwrap(self.layout(.circle).statusRing(in: self.square, inset: self.inset, from: 0.0, through: 0.0).first)
        let heartTop = try XCTUnwrap(self.layout(.heart).statusRing(in: self.square, inset: self.inset, from: 0.0, through: 0.0).first)
        let cleft = self.center.y - DualRoundVideoShape.heart.profile.radius(at: -.pi / 2.0) * self.square.width / 2.0
        XCTAssertLessThan(circleTop.y, cleft, "the circle's ring is inside the cleft")
        XCTAssertEqual(heartTop.y, cleft + self.inset, accuracy: 0.5)
        XCTAssertEqual(heartTop.x, self.center.x, accuracy: 0.01)
    }

    func testTheRingRunsClockwiseThroughItsFraction() throws {
        // Half a turn ends at 6 o'clock (the shapes are symmetric left to right), past 3 o'clock on the way.
        let half = self.layout(.heart).statusRing(in: self.square, inset: self.inset, from: 0.0, through: 0.5)
        let last = try XCTUnwrap(half.last)
        XCTAssertEqual(last.x, self.center.x, accuracy: 0.01)
        XCTAssertGreaterThan(last.y, self.center.y)
        XCTAssertGreaterThan(half[half.count / 2].x, self.center.x)
        // A view-once message's ring runs from its progress round to 12 o'clock.
        let rest = self.layout(.heart).statusRing(in: self.square, inset: self.inset, from: 0.25, through: 1.0)
        let first = try XCTUnwrap(rest.first)
        XCTAssertGreaterThan(first.x, self.center.x)
        // At 3 o'clock's angle; the heart's side tilts its normal, so a few points off the centre's height.
        XCTAssertEqual(first.y, self.center.y, accuracy: 8.0)
        XCTAssertEqual(try XCTUnwrap(rest.last).x, self.center.x, accuracy: 0.01)
    }

    func testAnEmptyArcIsOnePoint() {
        // At 0 the ring is a dot at 12 o'clock, as the circle's zero-length arc with round caps.
        let points = self.layout(.heart).statusRing(in: self.square, inset: self.inset, from: 0.3, through: 0.3)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0], points[1])
    }
}
