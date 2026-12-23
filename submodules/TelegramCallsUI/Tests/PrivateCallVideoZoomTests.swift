import Foundation
import UIKit
import XCTest
import CallScreen

/// Pins the pinch-to-zoom of a 1:1 call's full-screen video: the pinch's scale clamped to group calls' limits (1...10,
/// `PinchSourceContainerNode.maxPinchScale`), the point under the fingers kept under them as `PinchController` keeps it,
/// and the pan clamped so that the zoomed video never uncovers its container on an axis it fills (and stays centered
/// on an axis it does not fill, a letterboxed video's).
final class PrivateCallVideoZoomTests: XCTestCase {
    private let containerSize = CGSize(width: 400.0, height: 800.0)

    private func zoom(scale: CGFloat, pinchLocation: CGPoint, translation: CGPoint = CGPoint(), contentSize: CGSize? = nil) -> PrivateCallVideoZoom {
        return PrivateCallVideoZoom(gestureScale: scale, pinchLocation: pinchLocation, translation: translation, containerSize: self.containerSize, contentSize: contentSize ?? self.containerSize)
    }

    /// Where a point of the container's content lands on screen under the zoom's transform, applied about the
    /// container's center as a `sublayerTransform` is.
    private func apply(_ zoom: PrivateCallVideoZoom, to point: CGPoint) -> CGPoint {
        let center = CGPoint(x: self.containerSize.width * 0.5, y: self.containerSize.height * 0.5)
        let t = CATransform3DGetAffineTransform(zoom.transform)
        let mapped = CGPoint(x: point.x - center.x, y: point.y - center.y).applying(t)
        return CGPoint(x: mapped.x + center.x, y: mapped.y + center.y)
    }

    func testPinchingInBelowOneKeepsTheVideoAtItsSize() {
        let zoom = self.zoom(scale: 0.4, pinchLocation: CGPoint(x: 100.0, y: 300.0), translation: CGPoint(x: 30.0, y: -50.0))
        XCTAssertEqual(zoom.scale, 1.0)
        XCTAssertEqual(zoom.offset, CGPoint())
        XCTAssertTrue(CATransform3DIsIdentity(zoom.transform))
    }

    func testScaleIsLimitedAsInGroupCalls() {
        let zoom = self.zoom(scale: 25.0, pinchLocation: CGPoint(x: 200.0, y: 400.0))
        XCTAssertEqual(zoom.scale, PrivateCallVideoZoom.maxScale)
        XCTAssertEqual(PrivateCallVideoZoom.maxScale, 10.0)
    }

    func testPointUnderTheFingersStaysUnderThem() {
        let pinchLocation = CGPoint(x: 120.0, y: 300.0)
        let zoom = self.zoom(scale: 2.0, pinchLocation: pinchLocation)
        let mapped = self.apply(zoom, to: pinchLocation)
        XCTAssertEqual(mapped.x, pinchLocation.x, accuracy: 0.001)
        XCTAssertEqual(mapped.y, pinchLocation.y, accuracy: 0.001)
    }

    func testZoomedVideoFollowsTheFingersPan() {
        let pinchLocation = CGPoint(x: 200.0, y: 400.0)
        let translation = CGPoint(x: 40.0, y: -60.0)
        let zoom = self.zoom(scale: 3.0, pinchLocation: pinchLocation, translation: translation)
        let mapped = self.apply(zoom, to: pinchLocation)
        XCTAssertEqual(mapped.x, pinchLocation.x + translation.x, accuracy: 0.001)
        XCTAssertEqual(mapped.y, pinchLocation.y + translation.y, accuracy: 0.001)
    }

    /// A pinch at the container's corner, or a pan past the zoomed video's edge, stops with that edge at the
    /// container's edge.
    func testPanStopsAtTheVideosEdges() {
        let zoom = self.zoom(scale: 2.0, pinchLocation: CGPoint(x: 0.0, y: 0.0), translation: CGPoint(x: 500.0, y: 900.0))
        XCTAssertEqual(zoom.offset.x, 200.0, accuracy: 0.001)
        XCTAssertEqual(zoom.offset.y, 400.0, accuracy: 0.001)
        let topLeft = self.apply(zoom, to: CGPoint())
        XCTAssertEqual(topLeft.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(topLeft.y, 0.0, accuracy: 0.001)

        let opposite = self.zoom(scale: 2.0, pinchLocation: CGPoint(x: 400.0, y: 800.0), translation: CGPoint(x: -500.0, y: -900.0))
        let bottomRight = self.apply(opposite, to: CGPoint(x: 400.0, y: 800.0))
        XCTAssertEqual(bottomRight.x, 400.0, accuracy: 0.001)
        XCTAssertEqual(bottomRight.y, 800.0, accuracy: 0.001)
    }

    /// A landscape video letterboxed in a portrait container: zoomed until its height still leaves bars, it stays
    /// centered vertically and pans only horizontally; zoomed past filling the height, it pans up to its edges.
    func testLetterboxedVideoStaysCenteredOnTheAxisItDoesNotFill() {
        let contentSize = CGSize(width: 400.0, height: 225.0)
        let partial = self.zoom(scale: 2.0, pinchLocation: CGPoint(x: 100.0, y: 300.0), translation: CGPoint(x: 0.0, y: 200.0), contentSize: contentSize)
        XCTAssertEqual(partial.offset.y, 0.0)
        XCTAssertEqual(partial.offset.x, 100.0, accuracy: 0.001)

        let filling = self.zoom(scale: 4.0, pinchLocation: CGPoint(x: 200.0, y: 400.0), translation: CGPoint(x: 0.0, y: 500.0), contentSize: contentSize)
        XCTAssertEqual(filling.offset.y, (4.0 * 225.0 - 800.0) * 0.5, accuracy: 0.001)
    }

    func testPinchTranslationFollowsTheFingersCentroid() {
        var pinch = PrivateCallVideoPinch(location: CGPoint(x: 100.0, y: 200.0), numberOfTouches: 2)
        XCTAssertEqual(pinch.pinchLocation, CGPoint(x: 100.0, y: 200.0))
        XCTAssertEqual(pinch.translation, CGPoint())
        pinch.update(location: CGPoint(x: 130.0, y: 180.0), numberOfTouches: 2)
        XCTAssertEqual(pinch.translation, CGPoint(x: 30.0, y: -20.0))
        XCTAssertEqual(pinch.pinchLocation, CGPoint(x: 100.0, y: 200.0))
    }

    /// The centroid jumps when a finger lifts or comes down again; the video must not jump with it.
    func testFingerCountChangeDoesNotJumpTheTranslation() {
        var pinch = PrivateCallVideoPinch(location: CGPoint(x: 100.0, y: 200.0), numberOfTouches: 2)
        pinch.update(location: CGPoint(x: 130.0, y: 180.0), numberOfTouches: 2)
        pinch.update(location: CGPoint(x: 230.0, y: 280.0), numberOfTouches: 1)
        XCTAssertEqual(pinch.translation, CGPoint(x: 30.0, y: -20.0))
        pinch.update(location: CGPoint(x: 240.0, y: 270.0), numberOfTouches: 1)
        XCTAssertEqual(pinch.translation, CGPoint(x: 40.0, y: -30.0))
        pinch.update(location: CGPoint(x: 140.0, y: 170.0), numberOfTouches: 2)
        XCTAssertEqual(pinch.translation, CGPoint(x: 40.0, y: -30.0))
    }
}
