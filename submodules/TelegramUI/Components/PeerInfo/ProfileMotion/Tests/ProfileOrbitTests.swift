import XCTest
import CoreGraphics
import Display
@testable import ProfileMotion

/// The gifts' orbits (slice 8a, F §2.8, §4.3): the prototype's `Gifts/Orbit.swift`, ported.
final class ProfileOrbitTests: XCTestCase {
    private let center = CGPoint(x: 201.0, y: 136.0)

    private func makeOrbit(_ count: Int) -> ProfileOrbit {
        let orbit = ProfileOrbit(ids: (0 ..< count).map { "g\($0)" })
        orbit.center = self.center
        orbit.avatarRadius = 60.0
        orbit.bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        return orbit
    }

    @discardableResult
    private func run(_ orbit: ProfileOrbit, seconds: Double, from start: Double = 0.0, step: Double = 1.0 / 60.0) -> (moments: [ProfileOrbitMoment], now: Double) {
        var now = start
        var moments: [ProfileOrbitMoment] = []
        var elapsed = 0.0
        while elapsed < seconds - 1e-9 {
            now += step
            elapsed += step
            moments = orbit.step(dt: step, now: now, pulse: .silence)
        }
        return (moments, now)
    }

    private func wrap(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 2.0 * .pi)
        if x < 0.0 {
            x += 2.0 * .pi
        }
        return x
    }

    func test_rings_numbers() {
        XCTAssertEqual(ProfileOrbitRing.all.map(\.radius), [96.0, 138.0, 176.0])
        XCTAssertEqual(ProfileOrbitRing.all.map(\.tilt), [30.0, 26.0, 22.0])
        XCTAssertEqual(ProfileOrbitRing.all.map(\.roll), [14.0, -10.0, 6.0])
        XCTAssertEqual(ProfileOrbitRing.all.map(\.size), [30.0, 26.0, 22.0])
        XCTAssertEqual((0 ..< 6).map { ProfileOrbitRing.forGift($0).radius }, [138.0, 96.0, 176.0, 138.0, 96.0, 176.0])
    }

    func test_ring_point_nearAtHalfPi() {
        for ring in ProfileOrbitRing.all {
            let near = ring.point(.pi / 2.0, around: self.center)
            let far = ring.point(-.pi / 2.0, around: self.center)
            XCTAssertGreaterThan(near.z, 0.0)
            XCTAssertLessThan(far.z, 0.0)
            XCTAssertGreaterThan(near.y, self.center.y)
            XCTAssertLessThan(far.y, self.center.y)
            for step in 0 ..< 36 {
                XCTAssertLessThanOrEqual(ring.point(Double(step) * .pi / 18.0, around: self.center).z, near.z + 1e-9)
            }
        }
    }

    func test_partners_opposite() {
        let orbit = self.makeOrbit(6)
        let angles = Dictionary(uniqueKeysWithValues: orbit.satellites.map { ($0.id, $0.angle) })
        XCTAssertEqual(self.wrap(angles["g3"]! - angles["g0"]!), .pi, accuracy: 1e-9)
        XCTAssertEqual(self.wrap(angles["g4"]! - angles["g1"]!), .pi, accuracy: 1e-9)
        XCTAssertEqual(self.wrap(angles["g5"]! - angles["g2"]!), .pi, accuracy: 1e-9)
    }

    func test_crowdScale() {
        XCTAssertEqual(profileOrbitCrowdScale(count: 1), 1.0)
        XCTAssertEqual(profileOrbitCrowdScale(count: 3), 1.0)
        XCTAssertEqual(profileOrbitCrowdScale(count: 4), 0.92, accuracy: 1e-9)
        XCTAssertEqual(profileOrbitCrowdScale(count: 5), 0.86, accuracy: 1e-9)
        XCTAssertEqual(profileOrbitCrowdScale(count: 6), 0.8, accuracy: 1e-9)
        XCTAssertEqual(profileOrbitCrowdScale(count: 7), 0.74, accuracy: 1e-9)
        XCTAssertEqual(profileOrbitCrowdScale(count: 20), 0.5, accuracy: 1e-9)
    }

    func test_formation_spreadsEvenly() {
        let orbit = self.makeOrbit(3)
        orbit.setAngles(["g0": 0.0, "g1": 0.2, "g2": 0.4])
        // The correction is at most ±55 % of the 0.35 rad/s cruise: the formation takes about half a minute to even out.
        self.run(orbit, seconds: 60.0)
        let angles = orbit.satellites.map { self.wrap($0.angle) }.sorted()
        let gaps = [angles[1] - angles[0], angles[2] - angles[1], 2.0 * .pi - angles[2] + angles[0]]
        for gap in gaps {
            XCTAssertEqual(gap, 2.0 * .pi / 3.0, accuracy: 0.05)
        }
    }

    func test_cruise_speed() {
        let orbit = self.makeOrbit(1)
        let start = orbit.satellites[0].angle
        self.run(orbit, seconds: 1.0)
        XCTAssertEqual(orbit.satellites[0].angle - start, 0.35, accuracy: 0.01)

        let still = self.makeOrbit(1)
        still.cruise = 0.0
        let stillStart = still.satellites[0].angle
        self.run(still, seconds: 1.0)
        XCTAssertEqual(still.satellites[0].angle - stillStart, 0.0, accuracy: 1e-9)
    }

    func test_grab_nearestByDepth() {
        let orbit = self.makeOrbit(2)
        // Two drops on top of each other on the screen, the second nearer.
        orbit.setAngles(["g0": .pi / 2.0, "g1": .pi / 2.0])
        let moments = self.run(orbit, seconds: 1.0 / 60.0).moments
        let near = moments.max(by: { $0.z < $1.z })!
        let event = orbit.drag(translation: .zero, from: near.position, now: 1.0)
        XCTAssertEqual(event, .grabbed(near.id))
        XCTAssertEqual(orbit.satellites.first(where: { $0.id == near.id })!.speed, 0.0)

        let other = self.makeOrbit(1)
        self.run(other, seconds: 1.0 / 60.0)
        XCTAssertEqual(other.drag(translation: .zero, from: CGPoint(x: 5.0, y: 860.0), now: 1.0), .spinStarted)
    }

    func test_tap_isShortAndStill() {
        let orbit = self.makeOrbit(1)
        var (moments, now) = self.run(orbit, seconds: 1.0 / 60.0)
        let id = moments[0].id
        XCTAssertEqual(orbit.drag(translation: .zero, from: moments[0].position, now: now), .grabbed(id))
        XCTAssertEqual(orbit.release(translation: CGSize(width: 2.0, height: 1.0), velocity: .zero, now: now + 0.1), .tapped(id))
        (moments, now) = self.run(orbit, seconds: 1.0 / 60.0, from: now + 0.1)
        XCTAssertNotEqual(moments[0].pop, 0.0)

        // A tap opens the gift (ruling 1): an ordinary tap of 0.3 s is still one (8a review I6).
        let ordinary = self.makeOrbit(1)
        let ordinaryMoments = self.run(ordinary, seconds: 1.0 / 60.0)
        _ = ordinary.drag(translation: .zero, from: ordinaryMoments.moments[0].position, now: ordinaryMoments.now)
        XCTAssertEqual(ordinary.release(translation: .zero, velocity: .zero, now: ordinaryMoments.now + 0.3), .tapped("g0"))

        let slow = self.makeOrbit(1)
        let slowMoments = self.run(slow, seconds: 1.0 / 60.0)
        _ = slow.drag(translation: .zero, from: slowMoments.moments[0].position, now: slowMoments.now)
        XCTAssertEqual(slow.release(translation: .zero, velocity: .zero, now: slowMoments.now + 0.6), .released("g0"))

        let moved = self.makeOrbit(1)
        let movedMoments = self.run(moved, seconds: 1.0 / 60.0)
        _ = moved.drag(translation: .zero, from: movedMoments.moments[0].position, now: movedMoments.now)
        XCTAssertEqual(moved.release(translation: CGSize(width: 20.0, height: 0.0), velocity: .zero, now: movedMoments.now + 0.1), .released("g0"))
    }

    func test_release_speedClamped() {
        let orbit = self.makeOrbit(1)
        let (moments, now) = self.run(orbit, seconds: 1.0 / 60.0)
        _ = orbit.drag(translation: .zero, from: moments[0].position, now: now)
        _ = orbit.release(translation: CGSize(width: 100.0, height: 100.0), velocity: CGSize(width: 1.0e6, height: 1.0e6), now: now + 0.5)
        let satellite = orbit.satellites[0]
        XCTAssertLessThanOrEqual(abs(satellite.speed), 8.0)
        XCTAssertLessThanOrEqual(hypot(satellite.offsetVelocity.x, satellite.offsetVelocity.y), 1500.0 + 1e-6)
    }

    func test_spin_turnsByReference() {
        let orbit = self.makeOrbit(3)
        let (_, now) = self.run(orbit, seconds: 1.0 / 60.0)
        let before = orbit.satellites.map(\.angle)
        XCTAssertEqual(orbit.drag(translation: .zero, from: CGPoint(x: 5.0, y: 860.0), now: now), .spinStarted)
        _ = orbit.drag(translation: CGSize(width: 138.0, height: 0.0), from: CGPoint(x: 5.0, y: 860.0), now: now + 0.1)
        for (satellite, angle) in zip(orbit.satellites, before) {
            XCTAssertEqual(satellite.angle - angle, -1.0, accuracy: 1e-9)
        }
        XCTAssertEqual(orbit.release(translation: CGSize(width: 138.0, height: 0.0), velocity: CGSize(width: -600.0, height: 0.0), now: now + 0.2), .spinReleased(fast: true))
        for satellite in orbit.satellites {
            XCTAssertEqual(satellite.speed, 600.0 / 138.0, accuracy: 1e-9)
        }

        let gentle = self.makeOrbit(3)
        let gentleNow = self.run(gentle, seconds: 1.0 / 60.0).now
        _ = gentle.drag(translation: .zero, from: CGPoint(x: 5.0, y: 860.0), now: gentleNow)
        XCTAssertEqual(gentle.release(translation: .zero, velocity: CGSize(width: -100.0, height: 0.0), now: gentleNow + 0.2), .spinReleased(fast: false))
    }

    func test_held_grows() {
        let orbit = self.makeOrbit(1)
        let (moments, now) = self.run(orbit, seconds: 1.0)
        let restRadius = moments[0].radius
        _ = orbit.drag(translation: .zero, from: moments[0].position, now: now)
        let held = self.run(orbit, seconds: 1.0, from: now).moments
        XCTAssertEqual(held[0].grow, 1.0, accuracy: 0.05)
        XCTAssertTrue(held[0].held)
        // The held drop has no perspective: three times the ring's size.
        XCTAssertEqual(held[0].radius, ProfileOrbitRing.forGift(0).size * 3.0, accuracy: 1.5)
        XCTAssertNotEqual(restRadius, held[0].radius)
    }

    func test_setIds_keepsAndRemoves() {
        let orbit = ProfileOrbit(ids: ["a", "b", "c"])
        orbit.center = self.center
        let now = self.run(orbit, seconds: 1.0).now
        let kept = Dictionary(uniqueKeysWithValues: orbit.satellites.map { ($0.id, $0.angle) })
        orbit.setIds(["b", "c", "d"])
        XCTAssertEqual(orbit.satellites.first(where: { $0.id == "b" })!.angle, kept["b"]!)
        XCTAssertEqual(orbit.satellites.first(where: { $0.id == "c" })!.angle, kept["c"]!)
        XCTAssertEqual(orbit.satellites.first(where: { $0.id == "d" })!.presence, 0.0)
        let moments = self.run(orbit, seconds: 2.0, from: now).moments
        XCTAssertEqual(Set(moments.map(\.id)), ["b", "c", "d"])
        XCTAssertEqual(moments.first(where: { $0.id == "d" })!.presence, 1.0, accuracy: 0.02)
    }

    /// A list change that removes the held drop ends the touch: later finger moves start nothing until a new touch.
    func test_setIds_dropsHeldTouch() {
        let orbit = self.makeOrbit(2)
        let (moments, now) = self.run(orbit, seconds: 1.0 / 60.0)
        let held = moments.max(by: { $0.z < $1.z })!
        XCTAssertEqual(orbit.drag(translation: .zero, from: held.position, now: now), .grabbed(held.id))
        XCTAssertTrue(orbit.hasTouch)
        orbit.setIds(orbit.satellites.map(\.id).filter { $0 != held.id })
        XCTAssertFalse(orbit.hasTouch)
        _ = orbit.drag(translation: .zero, from: CGPoint(x: 5.0, y: 860.0), now: now)
        XCTAssertTrue(orbit.hasTouch)
        orbit.cancelTouch()
        XCTAssertFalse(orbit.hasTouch)
    }

    /// A touch-down grab reaches 1.1 radii, not the prototype's 1.5 for a drag that recognises at 6 pt (8a review C1).
    func test_grab_reach() {
        let orbit = self.makeOrbit(1)
        let moment = self.run(orbit, seconds: 1.0 / 60.0).moments[0]
        let far = CGPoint(x: moment.position.x + moment.radius * 1.3, y: moment.position.y)
        XCTAssertNil(orbit.hitTest(far))
        let near = CGPoint(x: moment.position.x + moment.radius * 1.0, y: moment.position.y)
        XCTAssertEqual(orbit.hitTest(near), moment.id)
    }

    /// The avatar covers the drops behind it: a touch inside the avatar's circle never takes one of them (8a review C1).
    func test_grab_ignoresDropsBehindAvatar() {
        let orbit = self.makeOrbit(1)
        // The far point of the middle ring: behind the avatar, its centre inside the avatar's circle.
        orbit.setAngles(["g0": -.pi / 2.0 + 0.2])
        let moment = self.run(orbit, seconds: 1.0 / 60.0).moments[0]
        XCTAssertLessThan(moment.z, 0.0)
        // 0.9 radii from the drop towards the avatar's middle: within the drop's reach, inside the avatar's circle.
        let dx = self.center.x - moment.position.x
        let dy = self.center.y - moment.position.y
        let d = hypot(dx, dy)
        let inside = CGPoint(x: moment.position.x + dx / d * moment.radius * 0.9, y: moment.position.y + dy / d * moment.radius * 0.9)
        XCTAssertLessThan(hypot(inside.x - self.center.x, inside.y - self.center.y), orbit.avatarRadius)
        XCTAssertNil(orbit.hitTest(inside))
        // Outside the avatar, the same drop is taken.
        let outside = CGPoint(x: moment.position.x - dx / d * moment.radius * 0.5, y: moment.position.y - dy / d * moment.radius * 0.5)
        XCTAssertGreaterThan(hypot(outside.x - self.center.x, outside.y - self.center.y), orbit.avatarRadius)
        XCTAssertEqual(orbit.hitTest(outside), moment.id)
    }

    /// Reduce Motion: arrivals and a grab come in without overshoot, a tap does not bounce (spec §7, 8a review I2).
    func test_reduceMotion_noOvershoot() {
        let orbit = ProfileOrbit(ids: [])
        orbit.center = self.center
        orbit.reduceMotion = true
        orbit.setIds(["a"])
        var now = 0.0
        var maxPresence = 0.0
        for _ in 0 ..< 180 {
            now += 1.0 / 60.0
            let moments = orbit.step(dt: 1.0 / 60.0, now: now, pulse: .silence)
            maxPresence = max(maxPresence, moments[0].presence)
        }
        XCTAssertLessThanOrEqual(maxPresence, 1.0 + 1e-6)
        let moment = orbit.step(dt: 1.0 / 60.0, now: now, pulse: .silence)[0]
        _ = orbit.drag(translation: .zero, from: moment.position, now: now)
        var maxGrow = 0.0
        for _ in 0 ..< 120 {
            now += 1.0 / 60.0
            maxGrow = max(maxGrow, orbit.step(dt: 1.0 / 60.0, now: now, pulse: .silence)[0].grow)
        }
        XCTAssertLessThanOrEqual(maxGrow, 1.0 + 1e-6)
        XCTAssertEqual(orbit.release(translation: .zero, velocity: .zero, now: now + 0.1), .released("a"))
        _ = orbit.step(dt: 1.0 / 60.0, now: now + 0.12, pulse: .silence)
        let tapOrbit = ProfileOrbit(ids: ["b"])
        tapOrbit.center = self.center
        tapOrbit.reduceMotion = true
        let tapMoment = tapOrbit.step(dt: 1.0 / 60.0, now: 1.0, pulse: .silence)[0]
        _ = tapOrbit.drag(translation: .zero, from: tapMoment.position, now: 1.0)
        XCTAssertEqual(tapOrbit.release(translation: .zero, velocity: .zero, now: 1.05), .tapped("b"))
        XCTAssertEqual(tapOrbit.step(dt: 1.0 / 60.0, now: 1.08, pulse: .silence)[0].pop, 0.0)
    }

    /// A cancelled hold sends the drop back to the near half of its ring, as a release does (8a review minor).
    func test_cancelTouch_rehomesHeld() {
        let orbit = self.makeOrbit(1)
        orbit.setAngles(["g0": -.pi / 2.0 + 0.6])
        var (moments, now) = self.run(orbit, seconds: 1.0 / 60.0)
        _ = orbit.drag(translation: .zero, from: moments[0].position, now: now)
        (moments, now) = self.run(orbit, seconds: 0.5, from: now)
        orbit.cancelTouch()
        let angle = self.wrap(orbit.satellites[0].angle)
        XCTAssertGreaterThan(angle, 0.0)
        XCTAssertLessThan(angle, .pi)
        XCTAssertFalse(orbit.hasTouch)
    }

    func test_ticker_keepsClockRunning() {
        let motion = ProfileMotion(reduceMotion: { false })
        var needs = true
        var ticks = 0
        let ticker = motion.addTicker { _ in
            ticks += 1
            return needs
        }
        XCTAssertTrue(motion.isRunning)
        motion.step(1.0 / 60.0)
        XCTAssertEqual(ticks, 1)
        XCTAssertTrue(motion.isRunning)
        needs = false
        motion.step(1.0 / 60.0)
        XCTAssertFalse(motion.isRunning)
        motion.step(1.0 / 60.0)
        XCTAssertEqual(ticks, 2)
        needs = true
        ticker.wake()
        XCTAssertTrue(motion.isRunning)
        ticker.invalidate()
        XCTAssertFalse(motion.isRunning)
    }

    // MARK: - The state as a value (the gifts' baked motion, 2026-11-18)

    /// A bake steps a copy of the orbit ahead and hands its state back: a restored orbit steps exactly as the one its state
    /// was taken from.
    func test_aRestoredOrbitStepsAsTheOneItWasTakenFrom() {
        let ids = ["a", "b", "c", "d", "e"]
        let original = ProfileOrbit(ids: ids)
        original.center = self.center
        for _ in 0 ..< 30 {
            _ = original.step(dt: 1.0 / 120.0, now: 0.0, pulse: .silence)
        }
        original.setIds(ids + ["f"])
        for _ in 0 ..< 10 {
            _ = original.step(dt: 1.0 / 120.0, now: 0.0, pulse: .silence)
        }
        let copy = ProfileOrbit(ids: ["x"])
        copy.restore(original.snapshot())
        for k in 0 ..< 240 {
            let now = Double(k) / 120.0
            XCTAssertEqual(copy.step(dt: 1.0 / 120.0, now: now, pulse: .silence), original.step(dt: 1.0 / 120.0, now: now, pulse: .silence), "step \(k)")
        }
    }

    func test_aSnapshotIsAValue() {
        let orbit = ProfileOrbit(ids: ["a", "b"])
        let state = orbit.snapshot()
        _ = orbit.step(dt: 1.0 / 60.0, now: 0.0, pulse: .silence)
        XCTAssertNotEqual(orbit.snapshot(), state)
        orbit.restore(state)
        XCTAssertEqual(orbit.snapshot(), state)
    }

    /// A drop landing after a mouse tap (the centered hold) is part of the state: restored, the copy lands as it does.
    func test_aLandingDropIsInTheSnapshot() {
        let orbit = ProfileOrbit(ids: ["a", "b", "c"], keepsHeldGiftCentered: true)
        orbit.center = CGPoint(x: 200.0, y: 136.0)
        orbit.avatarRadius = 60.0
        orbit.bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 320.0)
        var moments: [ProfileOrbitMoment] = []
        for i in 0 ..< 60 {
            moments = orbit.step(dt: 1.0 / 60.0, now: Double(i) / 60.0, pulse: .silence)
        }
        guard let target = moments.first(where: { $0.z > 0.0 }) else {
            return XCTFail("a drop on the near half")
        }
        _ = orbit.drag(translation: .zero, from: target.position, now: 1.0)
        _ = orbit.step(dt: 1.0 / 60.0, now: 1.0, pulse: .silence)
        _ = orbit.release(translation: .zero, velocity: .zero, now: 1.05)
        let copy = ProfileOrbit(ids: [])
        copy.restore(orbit.snapshot())
        for i in 0 ..< 30 {
            let now = 1.1 + Double(i) / 60.0
            XCTAssertEqual(copy.step(dt: 1.0 / 60.0, now: now, pulse: .silence), orbit.step(dt: 1.0 / 60.0, now: now, pulse: .silence))
        }
    }

    /// The bake's orbit takes the music's groove and none of its beats: the beats stay live on the drops' surface.
    func test_withoutBeatsKeepsTheGrooveAndDropsTheBeats() {
        let pulse = ProfileOrbitPulse(on: 1.0, beat: 0.8, bass: 0.6, energy: 0.7, recent: [.init(since: 0.1, accent: 1.0)])
        XCTAssertEqual(pulse.withoutBeats, ProfileOrbitPulse(on: 1.0, beat: 0.0, bass: 0.0, energy: 0.7, recent: []))
    }

    func test_liveBeatOfSilenceChangesNothing() {
        let beat = profileGiftLiveBeat(pulse: .silence, distanceFromCenter: 120.0)
        XCTAssertEqual(beat.glow, 0.0)
        XCTAssertEqual(beat.liquid, 1.0)
        XCTAssertEqual(beat.radiusFactor, 1.0)
    }

    func test_liveBeatPulsesWithTheMusic() {
        let beat = profileGiftLiveBeat(pulse: ProfileOrbitPulse(on: 1.0, beat: 1.0, bass: 1.0, energy: 1.0, recent: [.init(since: 0.3, accent: 1.0)]), distanceFromCenter: 130.0)
        XCTAssertEqual(beat.glow, 0.8, accuracy: 1e-9)
        XCTAssertEqual(beat.liquid, 1.4, accuracy: 1e-9)
        XCTAssertNotEqual(beat.radiusFactor, 1.0)
    }
}
