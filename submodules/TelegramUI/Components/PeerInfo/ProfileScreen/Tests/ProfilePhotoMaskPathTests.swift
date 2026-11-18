import XCTest
import CoreGraphics

/// The photo's mask is baked as `path` keyframes (plan 3). Core Animation interpolates two paths only when their elements
/// match one for one, so the mask must have the same elements at every radius, 0 included (the open spring's overshoot
/// reaches a bottom radius of 0): plan 3's final review, Important 7.
final class ProfilePhotoMaskPathTests: XCTestCase {
    private func elementTypes(_ path: CGPath) -> [CGPathElementType] {
        var types: [CGPathElementType] = []
        path.applyWithBlock { element in
            types.append(element.pointee.type)
        }
        return types
    }

    func testTheMaskHasTheSameElementsAtEveryRadius() {
        let size = CGSize(width: 402.0, height: 402.0)
        let rounded = self.elementTypes(profilePhotoMaskPath(size: size, topRadius: 55.0, bottomRadius: 40.0))
        for (top, bottom) in [(55.0, 0.0), (0.0, 0.0), (0.0, 40.0), (55.0, 0.001), (1000.0, 1000.0)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(self.elementTypes(profilePhotoMaskPath(size: size, topRadius: top, bottomRadius: bottom)), rounded, "top \(top), bottom \(bottom)")
        }
    }

    func testARadiusOfZeroStillDrawsASquareCorner() {
        let size = CGSize(width: 100.0, height: 80.0)
        let box = profilePhotoMaskPath(size: size, topRadius: 0.0, bottomRadius: 0.0).boundingBoxOfPath
        XCTAssertEqual(box.minX, 0.0, accuracy: 0.01)
        XCTAssertEqual(box.minY, 0.0, accuracy: 0.01)
        XCTAssertEqual(box.maxX, 100.0, accuracy: 0.01)
        XCTAssertEqual(box.maxY, 80.0, accuracy: 0.01)
        XCTAssertTrue(profilePhotoMaskPath(size: size, topRadius: 0.0, bottomRadius: 0.0).contains(CGPoint(x: 99.99, y: 79.99)), "the corner is filled")
    }
}
