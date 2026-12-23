import XCTest
import CoreGraphics
@testable import ProfileMotion

/// A drop's Metal surface keeps one size for its life and its on-screen size is the layer's scale (the user,
/// 2026-11-18: "keep the blob surfaces always at the same size, and scale them as layers instead"; MetalEngine/CLAUDE.md).
final class ProfileGiftDropSurfaceTests: XCTestCase {
    func test_aDropIsDrawnAtItsRingsNearSideSize() {
        for ringIndex in ProfileOrbitRing.all.indices {
            let surface = profileGiftDropSurface(ringIndex: ringIndex)
            XCTAssertEqual(surface.radius, ProfileOrbitRing.all[ringIndex].size * 1.32, accuracy: 1e-9)
        }
    }

    func test_theSideHoldsTheBeatThePullAndTheHaloInWholeSteps() {
        for ringIndex in ProfileOrbitRing.all.indices {
            let surface = profileGiftDropSurface(ringIndex: ringIndex)
            let r: CGFloat = surface.radius
            let reach: CGFloat = r * 2.28 + 48.0 + r * 1.1
            XCTAssertEqual(surface.side.truncatingRemainder(dividingBy: 16.0), 0.0)
            XCTAssertGreaterThanOrEqual(surface.side, reach)
            XCTAssertLessThan(surface.side, reach + 16.0)
        }
    }

    func test_thePullIsInTheSurfacesPoints() {
        let pull = CGSize(width: 12.0, height: -5.0)
        let shown = profileGiftDropSurfacePull(pull, radius: 40.0, renderRadius: 40.0)
        let half = profileGiftDropSurfacePull(pull, radius: 20.0, renderRadius: 40.0)
        // The rubber band is the shown radius's (0.55 radii), drawn in the surface's points.
        let length = hypot(pull.width, pull.height)
        let limit = 20.0 * 0.55
        let rubber = limit * tanh(length / limit) / length
        XCTAssertEqual(half.width, pull.width * rubber * 2.0, accuracy: 1e-9)
        XCTAssertEqual(half.height, pull.height * rubber * 2.0, accuracy: 1e-9)
        XCTAssertLessThan(hypot(shown.width, shown.height), length)
    }

    func test_aPullNeverPassesItsBandInTheSurface() {
        let local = profileGiftDropSurfacePull(CGSize(width: 900.0, height: 0.0), radius: 3.0, renderRadius: 40.0)
        XCTAssertLessThanOrEqual(local.width, 40.0 * 0.55 + 1e-9)
    }

    func test_aDropWithNoSizeHasNoPull() {
        XCTAssertEqual(profileGiftDropSurfacePull(CGSize(width: 10.0, height: 4.0), radius: 0.0, renderRadius: 40.0), .zero)
        XCTAssertEqual(profileGiftDropSurfacePull(.zero, radius: 20.0, renderRadius: 40.0), .zero)
    }
}
