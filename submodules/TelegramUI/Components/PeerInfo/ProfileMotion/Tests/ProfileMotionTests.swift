import XCTest
import CoreGraphics
import Display
@testable import ProfileMotion

final class ProfileMotionTests: XCTestCase {
    private func run(_ motion: ProfileMotion, seconds: Double, step: Double = 1.0 / 120.0, sample: ((ProfileMotion) -> Void)? = nil) {
        var elapsed = 0.0
        while elapsed < seconds {
            motion.step(step)
            sample?(motion)
            elapsed += step
        }
    }

    // The expand spring comes to rest exactly on its target and reports it once.
    func test_motion_springSettlesAtTarget_completionOnce() {
        let motion = ProfileMotion(reduceMotion: { false })
        var completions = 0
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3), completion: {
            completions += 1
        })
        self.run(motion, seconds: 2.0)
        XCTAssertEqual(motion.value(.expand), 1.0)
        XCTAssertEqual(motion.velocity(.expand), 0.0)
        XCTAssertFalse(motion.isRunning)
        XCTAssertEqual(completions, 1)
    }

    // The clock is Display's closed-form spring, frame for frame (the prototype's `Motion.step`).
    func test_motion_springMatchesDisplaysClosedForm() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.animate(.expand, to: 1.0, .spring(0.42, bounce: 0.3))
        motion.step(1.0 / 60.0)
        let expected = NavigationTransitionSpring(duration: 0.42, bounce: 0.3).advance(value: 0.0, velocity: 0.0, target: 1.0, time: 1.0 / 60.0)
        XCTAssertEqual(motion.value(.expand), expected.value, accuracy: 1e-12)
        XCTAssertEqual(motion.velocity(.expand), expected.velocity, accuracy: 1e-9)
    }

    // Aiming a moving channel somewhere else keeps its velocity: no stop and restart.
    func test_motion_retargetKeepsVelocity() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        self.run(motion, seconds: 0.1)
        let before = motion.velocity(.expand)
        XCTAssertGreaterThan(before, 0.0)
        motion.animate(.expand, to: 0.5, .spring(0.42, bounce: 0.3))
        XCTAssertEqual(motion.velocity(.expand), before)
    }

    // The released stretch returns without overshooting the rest (no bounce).
    func test_motion_smoothNeverOvershoots() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.set(.stretch, 60.0)
        motion.animate(.stretch, to: 0.0, .smooth(0.42))
        var previous = motion.value(.stretch)
        self.run(motion, seconds: 1.5, sample: { motion in
            let value = motion.value(.stretch)
            XCTAssertGreaterThanOrEqual(value, 0.0)
            XCTAssertLessThanOrEqual(value, previous)
            previous = value
        })
        XCTAssertEqual(motion.value(.stretch), 0.0)
    }

    // Reduce Motion (spec §7): every spring loses its bounce.
    func test_motion_reduceMotion_springsDoNotOvershoot() {
        let motion = ProfileMotion(reduceMotion: { true })
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        var highest: CGFloat = 0.0
        self.run(motion, seconds: 2.0, sample: { motion in
            highest = max(highest, motion.value(.expand))
        })
        XCTAssertLessThanOrEqual(highest, 1.0)
        XCTAssertEqual(motion.value(.expand), 1.0)
    }

    // A point key settles within 0.05 pt, a fraction key within 0.0005 (`Motion.swift:203-204`).
    func test_motion_epsilonPerKey() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.set(.stretch, 0.04)
        motion.animate(.stretch, to: 0.0, .smooth(0.42))
        motion.set(.expand, 0.04)
        motion.animate(.expand, to: 0.0, .smooth(0.42))
        motion.set(.overscroll, 0.04)
        motion.animate(.overscroll, to: 0.0, .smooth(0.42))
        motion.set(.scroll, 166.04)
        motion.animate(.scroll, to: 166.0, .smooth(0.45))
        motion.step(1.0 / 120.0)
        XCTAssertEqual(motion.value(.stretch), 0.0)
        XCTAssertEqual(motion.value(.overscroll), 0.0)
        XCTAssertEqual(motion.value(.scroll), 166.0)
        XCTAssertNotEqual(motion.value(.expand), 0.0)
        XCTAssertTrue(motion.isRunning)
    }

    // `set` jumps and stops the channel; its pending completion never fires.
    func test_motion_setStopsTheChannel() {
        let motion = ProfileMotion(reduceMotion: { false })
        var completions = 0
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3), completion: {
            completions += 1
        })
        self.run(motion, seconds: 0.05)
        motion.set(.expand, 0.3)
        XCTAssertEqual(motion.value(.expand), 0.3)
        XCTAssertFalse(motion.isRunning)
        self.run(motion, seconds: 1.0)
        XCTAssertEqual(motion.value(.expand), 0.3)
        XCTAssertEqual(completions, 0)
    }

    // A long frame (a hitch) advances at most 0.05 s, as the prototype's clock.
    func test_motion_longFrameIsClamped() {
        let long = ProfileMotion(reduceMotion: { false })
        let short = ProfileMotion(reduceMotion: { false })
        long.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        short.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        long.step(0.5)
        short.step(0.05)
        XCTAssertEqual(long.value(.expand), short.value(.expand))
    }

    // Every step reports a frame once, after the values moved.
    func test_motion_onFrameAfterEachStep() {
        let motion = ProfileMotion(reduceMotion: { false })
        var frames: [CGFloat] = []
        motion.onFrame = { [unowned motion] in
            frames.append(motion.value(.expand))
        }
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        motion.step(1.0 / 60.0)
        motion.step(1.0 / 60.0)
        XCTAssertEqual(frames.count, 2)
        XCTAssertGreaterThan(frames[0], 0.0)
        XCTAssertGreaterThan(frames[1], frames[0])
    }

    // The clock steps by the display link's target timestamps, not by when the callback ran (final review I5): the first
    // frame advances nothing, later ones by the exact frame interval.
    func test_driver_frameIntervalFromTargetTimestamps() {
        XCTAssertEqual(ProfileMotionDriver.frameInterval(previousTarget: nil, target: 10.0), 0.0)
        XCTAssertEqual(ProfileMotionDriver.frameInterval(previousTarget: 10.0, target: 10.0 + 1.0 / 120.0), 1.0 / 120.0, accuracy: 1e-12)
        XCTAssertEqual(ProfileMotionDriver.frameInterval(previousTarget: 10.0, target: 9.99), 0.0)
    }

    /// A ticker alone does not run the page's frame (its header pass): only moving channels do (8a review I3).
    func test_ticker_doesNotRunOnFrame() {
        let motion = ProfileMotion(reduceMotion: { false })
        var frames = 0
        motion.onFrame = {
            frames += 1
        }
        let ticker = motion.addTicker { _ in
            return true
        }
        motion.step(1.0 / 60.0)
        motion.step(1.0 / 60.0)
        XCTAssertEqual(frames, 0)
        motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
        motion.step(1.0 / 60.0)
        XCTAssertEqual(frames, 1)
        ticker.invalidate()
    }
}
