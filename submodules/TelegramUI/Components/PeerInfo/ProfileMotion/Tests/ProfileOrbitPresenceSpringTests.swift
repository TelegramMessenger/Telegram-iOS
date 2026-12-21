import XCTest
import CoreGraphics
@testable import ProfileMotion

/// A gift's spring-in (`ProfileOrbit`'s presence spring) in closed form: baked as render-server keyframes during the
/// profile's open, then handed to the live orbit at its exact value and velocity (ProfileScreen/CLAUDE.md, "Gifts on
/// open").
final class ProfileOrbitPresenceSpringTests: XCTestCase {
    private func makeOrbit() -> ProfileOrbit {
        let orbit = ProfileOrbit(ids: [])
        orbit.center = CGPoint(x: 201.0, y: 136.0)
        orbit.avatarRadius = 60.0
        orbit.bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        return orbit
    }

    func test_theClosedFormFollowsTheOrbitsStep() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a"])
        let dt = 1.0 / 120.0
        var t = 0.0
        while t < 1.2 {
            let moments = orbit.step(dt: dt, now: t + dt, pulse: .silence)
            t += dt
            guard let presence = moments.first(where: { $0.id == "a" })?.presence else {
                XCTFail("no satellite at \(t)")
                return
            }
            // The orbit steps semi-implicit Euler (velocity first), which runs about half a step ahead of the exact
            // solution.
            XCTAssertEqual(presence, ProfileOrbitPresenceSpring.value(at: t + dt * 0.5), accuracy: 0.02, "at \(t)")
        }
    }

    func test_itOvershootsAboutAQuarter() {
        let peak = ProfileOrbitPresenceSpring.samples(rate: 120.0).max() ?? 0.0
        XCTAssertGreaterThan(peak, 1.2)
        XCTAssertLessThan(peak, 1.35)
        XCTAssertEqual(ProfileOrbitPresenceSpring.samples(rate: 120.0).first ?? -1.0, 0.0, accuracy: 1e-9)
        XCTAssertEqual(ProfileOrbitPresenceSpring.samples(rate: 120.0).last ?? 0.0, 1.0, accuracy: 0.001)
    }

    func test_theVelocityIsTheValuesSlope() {
        for t in [0.1, 0.3, 0.6] {
            let slope = (ProfileOrbitPresenceSpring.value(at: t + 0.0005) - ProfileOrbitPresenceSpring.value(at: t - 0.0005)) / 0.001
            XCTAssertEqual(ProfileOrbitPresenceSpring.velocity(at: t), slope, accuracy: 0.05, "at \(t)")
        }
    }

    /// The final review's I2: gifts that arrive after the open's hand-off (from the network) were handed the spring's
    /// value too and appeared at full size. Only baked satellites take the spring; the others start from nothing.
    func test_handOffGivesTheBakedTheirSpringAndTheRestNothing() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a", "b"])
        let moments = orbit.handOff(springTimes: ["a": 0.3], now: 0.0, pulse: .silence)
        XCTAssertEqual(moments.first(where: { $0.id == "a" })?.presence ?? -1.0, ProfileOrbitPresenceSpring.value(at: 0.3), accuracy: 1e-9)
        XCTAssertEqual(moments.first(where: { $0.id == "b" })?.presence ?? -1.0, 0.0, accuracy: 1e-9)
    }

    /// The final review's I1: the hand-off's own frame drew the bake's moments (presence 1) for a frame. The hand-off
    /// returns the moments at the handed presence.
    func test_handOffReturnsFreshMoments() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a"])
        orbit.setPresence(1.0, velocity: 0.0)
        _ = orbit.step(dt: 0.0, now: 0.0, pulse: .silence)
        let moments = orbit.handOff(springTimes: ["a": 0.39], now: 0.0, pulse: .silence)
        XCTAssertEqual(moments.first(where: { $0.id == "a" })?.presence ?? -1.0, ProfileOrbitPresenceSpring.value(at: 0.39), accuracy: 1e-9)
        XCTAssertGreaterThan(ProfileOrbitPresenceSpring.value(at: 0.39), 1.05)
    }

    /// A drop baked late (its gift known mid-open) springs from its own origin: at the hand-off it is earlier in its
    /// spring than one baked on time.
    func test_handOffTakesEachDropsOwnSpringTime() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a", "b"])
        let moments = orbit.handOff(springTimes: ["a": 0.41, "b": 0.12], now: 0.0, pulse: .silence)
        XCTAssertEqual(moments.first(where: { $0.id == "a" })?.presence ?? -1.0, ProfileOrbitPresenceSpring.value(at: 0.41), accuracy: 1e-9)
        XCTAssertEqual(moments.first(where: { $0.id == "b" })?.presence ?? -1.0, ProfileOrbitPresenceSpring.value(at: 0.12), accuracy: 1e-9)
    }

    /// The deferred minor found on Simulator B: the bake's step (dt 0) held the crowd scale at 1.0, so six drops sprang in a quarter
    /// larger than they sit and shrank for a second after the hand-off. The bake settles it first.
    func test_aSettledCrowdIsTheRestingOne() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(orbit.crowd, 1.0, accuracy: 1e-9)
        orbit.settleCrowd()
        XCTAssertEqual(orbit.crowd, Double(profileOrbitCrowdScale(count: 6)), accuracy: 1e-9)
        _ = orbit.step(dt: 1.0 / 120.0, now: 0.0, pulse: .silence)
        XCTAssertEqual(orbit.crowd, Double(profileOrbitCrowdScale(count: 6)), accuracy: 1e-9)
    }

    func test_setPresenceHandsOff() {
        let orbit = self.makeOrbit()
        orbit.setIds(["a", "b"])
        orbit.setPresence(0.7, velocity: 2.0)
        for satellite in orbit.satellites {
            XCTAssertEqual(satellite.presence, 0.7, accuracy: 1e-9)
        }
    }
}
