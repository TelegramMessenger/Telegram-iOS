import XCTest
import CoreGraphics
import ProfileModel
@testable import ProfileMotion

/// Where a gift's drop is drawn, from its orbit's moment and the page (`profileGiftDropPlacement`): the pull's spread,
/// the photo's scatter, the scroll's suck-in spiral and the melt, moved out of `ProfileGiftOrbitsView.layoutDrops` so the
/// live orbit and the gifts' baked motion run the same math (2026-11-18).
final class ProfileGiftDropPlacementTests: XCTestCase {
    private let rest = ProfileGiftPlacementInputs(
        center: CGPoint(x: 200.0, y: 136.0),
        suckCenter: CGPoint(x: 200.0, y: 136.0),
        stretch: 0.0,
        expand: 0.0,
        expandIsRising: false,
        gates: ProfileGiftOrbitsGates(shown: 1.0, scatterTarget: 0.0, suck: 0.0, isInteractive: true, isGone: false),
        shownFade: 1.0,
        reduceMotion: false
    )

    private func moment(x: CGFloat, y: CGFloat, z: CGFloat, radius: CGFloat, ring: Int) -> ProfileOrbitMoment {
        return ProfileOrbitMoment(id: "g", position: CGPoint(x: x, y: y), z: z, radius: radius, pull: .zero, squash: .zero, pop: 0.0, isPlaying: false, grow: 0.0, held: false, glow: 0.0, liquid: 1.0, beat: 0.0, presence: 1.0, ringIndex: ring)
    }

    func test_atRestADropIsWhereItsOrbitPutsIt() {
        let r = profileGiftDropPlacement(moment: self.moment(x: 260.0, y: 150.0, z: 20.0, radius: 26.0, ring: 1), flight: nil, inputs: self.rest, dt: 0.0, isClockRunning: false)
        XCTAssertEqual(r.placement.position, CGPoint(x: 260.0, y: 150.0))
        XCTAssertEqual(r.placement.radius, 26.0)
        XCTAssertEqual(r.placement.alpha, 1.0)
        XCTAssertTrue(r.placement.isFront)
    }

    func test_drawnInADropIsAtTheAvatarAndGone() {
        var inputs = self.rest
        inputs.gates.suck = 1.0
        inputs.suckCenter = CGPoint(x: 200.0, y: 40.0)
        let r = profileGiftDropPlacement(moment: self.moment(x: 260.0, y: 150.0, z: -20.0, radius: 26.0, ring: 1), flight: nil, inputs: inputs, dt: 0.0, isClockRunning: false)
        XCTAssertEqual(r.placement.position.x, 200.0, accuracy: 1e-6)
        XCTAssertEqual(r.placement.position.y, 40.0, accuracy: 1e-6)
        XCTAssertEqual(r.placement.alpha, 0.0)
        XCTAssertEqual(r.placement.radius, 26.0 * 0.3, accuracy: 1e-6)
        XCTAssertFalse(r.placement.isFront)
    }

    /// 250 pt out the delay is 0.3: at a suck of 0.3 the drop has not moved yet.
    func test_farDropsAreDrawnInLater() {
        var inputs = self.rest
        inputs.gates.suck = 0.3
        let r = profileGiftDropPlacement(moment: self.moment(x: 450.0, y: 136.0, z: 0.0, radius: 22.0, ring: 2), flight: nil, inputs: inputs, dt: 0.0, isClockRunning: false)
        XCTAssertEqual(r.placement.position.x, 450.0, accuracy: 1e-6)
        XCTAssertEqual(r.placement.position.y, 136.0, accuracy: 1e-6)
        XCTAssertEqual(r.placement.sucked, 0.0)
    }

    /// The clock still: the spread stands at its target, 0.45 + 0.12 a ring of the stretch, and the drop moves down 0.6 of
    /// the stretch.
    func test_thePullSpreadsTheDropsFromTheAvatar() {
        var inputs = self.rest
        inputs.stretch = 100.0
        let r = profileGiftDropPlacement(moment: self.moment(x: 300.0, y: 136.0, z: 0.0, radius: 30.0, ring: 0), flight: nil, inputs: inputs, dt: 0.0, isClockRunning: false)
        XCTAssertEqual(r.placement.position.x, 345.0, accuracy: 1e-6)
        XCTAssertEqual(r.placement.position.y, 196.0, accuracy: 1e-6)
    }

    func test_theSpringsMoveOnlyWithTheClock() {
        var inputs = self.rest
        inputs.stretch = 100.0
        let first = profileGiftDropPlacement(moment: self.moment(x: 300.0, y: 136.0, z: 0.0, radius: 30.0, ring: 0), flight: ProfileGiftFlight(spread: 0.0, scatter: 0.0), inputs: inputs, dt: 1.0 / 60.0, isClockRunning: true)
        XCTAssertGreaterThan(first.flight.spread, 0.0)
        XCTAssertLessThan(first.flight.spread, 45.0)
        XCTAssertEqual(first.flight.spreadTarget, 45.0, accuracy: 1e-6)
    }

    func test_thePhotoScattersAndMeltsTheDrops() {
        var inputs = self.rest
        inputs.gates.scatterTarget = 1.0
        let r = profileGiftDropPlacement(moment: self.moment(x: 300.0, y: 136.0, z: 0.0, radius: 30.0, ring: 0), flight: nil, inputs: inputs, dt: 0.0, isClockRunning: false)
        XCTAssertEqual(r.placement.out, 1.0)
        XCTAssertEqual(r.placement.alpha, 0.0)
        XCTAssertEqual(r.placement.radius, 24.0, accuracy: 1e-6)
    }
}
