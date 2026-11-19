import XCTest
import CoreGraphics
import CoreList
@testable import ProfileMotion

/// The photo's `expand` spring as a baked timeline (plan 3): `MotionTimeline.spring` from the channel's value, velocity,
/// target and spring plays exactly what the page's clock steps, so the header baked on it equals today's frames.
final class ProfileMotionTimelineTests: XCTestCase {
    private func timeline(of motion: ProfileMotion, beginTime: CFTimeInterval) -> MotionTimeline? {
        guard let spring = motion.spring(.expand) else {
            return nil
        }
        let bounce = motion.isReducingMotion ? 0.0 : CGFloat(spring.bounce)
        return MotionTimeline.spring(from: motion.value(.expand), velocity: motion.velocity(.expand), to: motion.target(.expand), spring: ScrollSpring(duration: spring.duration, bounce: bounce), beginTime: beginTime, landing: 0.0005)
    }

    func test_expandTimelineMatchesTheSteppedChannel() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.set(.expand, 0.0)
        motion.animate(.expand, to: 1.0, .spring(0.42, bounce: 0.2), velocity: 2.0)
        guard let timeline = self.timeline(of: motion, beginTime: 100.0) else {
            return XCTFail("a running channel has its spring")
        }
        var elapsed = 0.0
        while motion.isRunning(.expand), elapsed < 5.0 {
            motion.step(1.0 / 120.0)
            elapsed += 1.0 / 120.0
            // The channel snaps to its target on the step it lands; the timeline lands one vertex later, within the
            // landing tolerance (0.0005 of the expansion) at that step.
            XCTAssertEqual(motion.value(.expand), timeline.state(at: 100.0 + elapsed)[0], accuracy: motion.isRunning(.expand) ? 1e-6 : 0.0005)
        }
        XCTAssertEqual(timeline.duration, elapsed, accuracy: 1.5 / 120.0, "it lands with the channel")
    }

    func test_reduceMotionBakesWithoutTheBounce() {
        let motion = ProfileMotion(reduceMotion: { true })
        motion.set(.expand, 1.0)
        motion.animate(.expand, to: 0.0, .spring(0.42, bounce: 0.3))
        XCTAssertTrue(motion.isReducingMotion)
        guard let timeline = self.timeline(of: motion, beginTime: 0.0) else {
            return XCTFail("a running channel has its spring")
        }
        XCTAssertGreaterThanOrEqual(timeline.vertices.map { $0.channels[0] }.min() ?? -1.0, 0.0, "no overshoot past 0")
    }

    func test_aStillChannelHasNoSpring() {
        let motion = ProfileMotion(reduceMotion: { false })
        motion.set(.expand, 1.0)
        XCTAssertNil(motion.spring(.expand))
    }
}
