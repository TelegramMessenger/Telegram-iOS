import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// The toast over the paywall's card: its owner places it; it only measures itself and lays out what is in it.
@available(iOS 17.0, *)
final class GlassToastViewTests: XCTestCase {
    /// Review: it set its own bounds and position.
    func testMeasuringLeavesItWhereItsOwnerPutIt() {
        let toast = GlassToastView(icon: .recordingPaused, text: "**Recording paused.** Nothing is lost — continue right where you left off.", edge: .bottom)
        let frame = CGRect(x: 10.0, y: 20.0, width: 30.0, height: 40.0)
        toast.frame = frame
        let size = toast.size(within: 12.0 ... 381.0)
        XCTAssertEqual(toast.frame, frame)
        XCTAssertGreaterThanOrEqual(size.height, 50.0)
        XCTAssertLessThanOrEqual(size.width, 369.0)
    }

    /// On its edge's line, on the centre wanted or as near to it as keeps it within the limits.
    func testStandsOnItsEdge() {
        let size = CGSize(width: 200.0, height: 52.0)
        XCTAssertEqual(GlassToastView.frame(size: size, centerX: 196.5, edgeY: 300.0, edge: .bottom, within: 12.0 ... 381.0), CGRect(x: 96.5, y: 248.0, width: 200.0, height: 52.0))
        XCTAssertEqual(GlassToastView.frame(size: size, centerX: 60.0, edgeY: 60.0, edge: .top, within: 12.0 ... 381.0), CGRect(x: 12.0, y: 60.0, width: 200.0, height: 52.0))
    }

    /// Scaled down, it keeps touching its edge: it grows out of it and goes back into it.
    func testGrowsOutOfItsEdge() {
        let bottom = GlassToastView.grown(0.9, height: 52.0, edge: .bottom)
        XCTAssertEqual(CGPoint(x: 0.0, y: 26.0).applying(bottom).y, 26.0, accuracy: 0.0001)
        XCTAssertEqual(CGPoint(x: 100.0, y: 26.0).applying(bottom).x, 90.0, accuracy: 0.0001)
        let top = GlassToastView.grown(0.9, height: 52.0, edge: .top)
        XCTAssertEqual(CGPoint(x: 0.0, y: -26.0).applying(top).y, -26.0, accuracy: 0.0001)
    }
}
