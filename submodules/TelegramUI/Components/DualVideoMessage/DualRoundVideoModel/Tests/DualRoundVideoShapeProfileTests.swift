import XCTest
import CoreGraphics
import DualRoundVideoModel

/// A profile knows whether it is the circle from the moment it is made (asked of each camera on every refresh).
final class DualRoundVideoShapeProfileTests: XCTestCase {
    func testTheCircleIsTheCircle() {
        XCTAssertTrue(DualRoundVideoShapeProfile.circle.isCircle)
        XCTAssertTrue(DualRoundVideoShape.circle.profile.isCircle)
        XCTAssertTrue(DualRoundVideoShapeProfile(radii: [Float](repeating: 1.0, count: DualRoundVideoShape.samples)).isCircle)
    }

    func testAnyOtherRadiusIsNot() {
        var radii = [Float](repeating: 1.0, count: DualRoundVideoShape.samples)
        radii[DualRoundVideoShape.samples / 3] = 1.0001
        XCTAssertFalse(DualRoundVideoShapeProfile(radii: radii).isCircle)
        for shape in DualRoundVideoShape.allCases where shape != .circle {
            XCTAssertFalse(shape.profile.isCircle, "\(shape)")
        }
    }

    func testAMixFollowsItsRadii() {
        let heart = DualRoundVideoShape.heart.profile
        XCTAssertTrue(DualRoundVideoShapeProfile.circle.mixed(with: heart, 0.0).isCircle)
        XCTAssertFalse(DualRoundVideoShapeProfile.circle.mixed(with: heart, 0.5).isCircle)
        XCTAssertFalse(DualRoundVideoShapeProfile.circle.mixed(with: heart, 1.0).isCircle)
        XCTAssertTrue(heart.mixed(with: DualRoundVideoShapeProfile.circle, 1.0).isCircle)
    }

    /// A shape's own profile has its tightest curves worked out ahead (the progress bar asks them 30 times a second):
    /// the same as worked out when asked, and the profile equal to any other of the same radii.
    func testAShapesTightestCurvesAreTheOnesItsRadiiHave() {
        for shape in DualRoundVideoShape.allCases {
            let own = shape.profile
            let fresh = DualRoundVideoShapeProfile(radii: own.radii)
            XCTAssertEqual(own.tightestDent, fresh.tightestDent, "\(shape)")
            XCTAssertEqual(own.tightestBulge, fresh.tightestBulge, "\(shape)")
            XCTAssertEqual(own, fresh, "\(shape)")
            let outline = own.outlinePoints(center: .zero, radius: 100.0, offset: 24.0, angles: [0.3, 1.7, 4.0])
            XCTAssertEqual(outline, fresh.outlinePoints(center: .zero, radius: 100.0, offset: 24.0, angles: [0.3, 1.7, 4.0]), "\(shape)")
            let inside = own.outlinePoints(center: .zero, radius: 100.0, offset: -30.0, angles: [0.3, 1.7, 4.0])
            XCTAssertEqual(inside, fresh.outlinePoints(center: .zero, radius: 100.0, offset: -30.0, angles: [0.3, 1.7, 4.0]), "\(shape)")
        }
        // A heart has both: a dent at its top, a tip at its bottom.
        XCTAssertLessThan(DualRoundVideoShape.heart.profile.tightestDent, .greatestFiniteMagnitude)
        XCTAssertLessThan(DualRoundVideoShape.heart.profile.tightestBulge, .greatestFiniteMagnitude)
        XCTAssertNotEqual(DualRoundVideoShape.heart.profile.tightestDent, DualRoundVideoShape.heart.profile.tightestBulge)
    }
}
