import XCTest
import UIKit
@testable import CoreListDemo

/// Followers: layer properties that are functions of a motion timeline's state, baked into one keyframe animation
/// each on the timeline's own vertices and clock, so the render server plays them in phase with the content.
final class MotionFollowerTests: XCTestCase {
    private func timeline(beginTime: CFTimeInterval = 10.0) -> MotionTimeline {
        var axis = ScrollAxis(offset: 0, min: 0, max: 2000, range: 800, rate: 0.998, scale: 3)
        axis.applyRelease(velocity: 2.5)
        return ScrollFlight(trajectory: Trajectory.build(from: axis), beginTime: beginTime).timeline
    }

    private func installed(_ layer: CALayer, _ keyPath: String) -> CAKeyframeAnimation? {
        layer.animation(forKey: MotionFollowerSet.key(for: keyPath)) as? CAKeyframeAnimation
    }

    /// What the render server shows for a non-additive `.linear` keyframe animation at layer-local `t` (scalar).
    private func presented(_ anim: CAKeyframeAnimation, at t: CFTimeInterval) -> CGFloat {
        let values = (anim.values as? [NSNumber] ?? []).map { CGFloat($0.doubleValue) }
        let keyTimes = (anim.keyTimes ?? []).map { CGFloat(truncating: $0) }
        let phase = CGFloat((t - anim.beginTime) / anim.duration)
        if phase <= keyTimes[0] { return values[0] }
        if phase >= keyTimes[keyTimes.count - 1] { return values[values.count - 1] }
        for i in 1..<keyTimes.count where phase <= keyTimes[i] {
            let span = keyTimes[i] - keyTimes[i - 1]
            guard span > 0 else { return values[i] }
            return values[i - 1] + (values[i] - values[i - 1]) * (phase - keyTimes[i - 1]) / span
        }
        return values[values.count - 1]
    }

    /// The timeline is on its clock's time (1000 s ahead of media time here), the follower's layer under a clock of its
    /// own (500 s ahead): it gets the begin time in its own time. Real times: Core Animation clamps a time before a
    /// layer's own start to 0.
    func testInstallGivesEachFollowerTheBeginTimeInItsOwnTime() {
        let clockParent = CALayer()
        clockParent.timeOffset = 1000.0
        let clock = CALayer()
        clockParent.addSublayer(clock)
        let layerParent = CALayer()
        layerParent.timeOffset = 500.0
        let layer = CALayer()
        layerParent.addSublayer(layer)
        let begin = clock.convertTime(CACurrentMediaTime(), from: nil)
        let followers = MotionFollowerSet()
        followers.follow(layer, keyPath: "position") { .point(CGPoint(x: 0, y: $0[0])) }
        followers.install(timeline(beginTime: begin), clock: clock)
        XCTAssertEqual(installed(layer, "position")?.beginTime ?? 0.0, begin - 500.0, accuracy: 1e-6)
    }

    func testAFollowerBakesTheFunctionAtEveryVertex() {
        let layer = CALayer()
        let followers = MotionFollowerSet()
        followers.follow(layer, keyPath: "position") { .point(CGPoint(x: 0, y: $0[0] * 0.5)) }
        let t = timeline()
        followers.install(t, clock: nil)
        guard let anim = installed(layer, "position") else { return XCTFail("installed") }
        let values = (anim.values as? [NSValue] ?? []).map(\.cgPointValue)
        XCTAssertEqual(values.count, t.vertices.count)
        for (value, vertex) in zip(values, t.vertices) {
            XCTAssertEqual(value, CGPoint(x: 0, y: vertex.channels[0] * 0.5))
        }
        for (keyTime, vertex) in zip(anim.keyTimes ?? [], t.vertices) {
            XCTAssertEqual(keyTime.doubleValue, vertex.t / t.duration, accuracy: 1e-12)
        }
        XCTAssertEqual(anim.beginTime, t.beginTime)
        XCTAssertEqual(anim.duration, t.duration)
        XCTAssertFalse(anim.isAdditive)
        XCTAssertEqual(anim.calculationMode, .linear)
    }

    func testTheModelIsParkedAtTheFinalState() {
        let layer = CALayer()
        let followers = MotionFollowerSet()
        followers.follow(layer, keyPath: "position") { .point(CGPoint(x: 0, y: $0[0] * 0.5)) }
        let t = timeline()
        followers.install(t, clock: nil)
        XCTAssertEqual(layer.position, CGPoint(x: 0, y: t.finalState[0] * 0.5))
    }

    func testInstallingAgainReplacesUnderTheSameKey() {
        let layer = CALayer()
        let followers = MotionFollowerSet()
        followers.follow(layer, keyPath: "opacity") { .scalar(1.0 - $0[0] / 2000.0) }
        followers.install(timeline(), clock: nil)
        followers.install(timeline(beginTime: 11.0), clock: nil)
        XCTAssertEqual(layer.animationKeys()?.filter { $0 == MotionFollowerSet.key(for: "opacity") }.count, 1)
        XCTAssertEqual(installed(layer, "opacity")?.beginTime, 11.0)
    }

    func testABrakedTimelineReplaysTheSameValuesUntilTheStop() {
        let full = timeline()
        let braked = full.truncated(at: full.beginTime + 0.1)
        let a = CALayer(), b = CALayer()
        let fa = MotionFollowerSet(), fb = MotionFollowerSet()
        fa.follow(a, keyPath: "opacity") { .scalar($0[0]) }
        fb.follow(b, keyPath: "opacity") { .scalar($0[0]) }
        fa.install(full, clock: nil)
        fb.install(braked, clock: nil)
        guard let animA = installed(a, "opacity"), let animB = installed(b, "opacity") else { return XCTFail("installed") }
        for step in 0..<12 {
            let t = full.beginTime + Double(step) * 0.008
            XCTAssertEqual(presented(animA, at: t), presented(animB, at: t), accuracy: 1e-6, "same until the stop")
        }
        XCTAssertEqual(presented(animB, at: full.beginTime + 0.5), presented(animB, at: full.beginTime + 0.1), accuracy: 1e-9)
    }

    func testApplyingAStateRemovesTheAnimationAndWritesTheModel() {
        let layer = CALayer()
        let followers = MotionFollowerSet()
        followers.follow(layer, keyPath: "position") { .point(CGPoint(x: 1, y: $0[0])) }
        followers.install(timeline(), clock: nil)
        followers.apply(state: [123])
        XCTAssertNil(installed(layer, "position"))
        XCTAssertEqual(layer.position, CGPoint(x: 1, y: 123))
    }

    func testPathAndColourFollowersBake() {
        let shape = CAShapeLayer()
        let gradient = CAGradientLayer()
        let followers = MotionFollowerSet()
        followers.follow(shape, keyPath: "path") { .path(CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: $0[0] / 10 + 1), transform: nil)) }
        followers.follow(gradient, keyPath: "colors") {
            .colors([UIColor(white: Swift.min(1, $0[0] / 2000), alpha: 1).cgColor, UIColor.black.cgColor])
        }
        followers.install(timeline(), clock: nil)
        XCTAssertTrue(installed(shape, "path")?.values?.first.map { CFGetTypeID($0 as CFTypeRef) == CGPath.typeID } ?? false)
        XCTAssertEqual((installed(gradient, "colors")?.values?.first as? [CGColor])?.count, 2)
        XCTAssertNotNil(shape.path)
        XCTAssertEqual((gradient.colors as? [CGColor])?.count, 2)
    }

    // MARK: - The engine publishes the brake and the splice

    private func makeEngine(max: CGFloat?) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: 0, max: max)
        return engine
    }

    private func fling(_ engine: PhysicsScrollEngine, velocity: CGFloat = -3000) {
        for state in [UIGestureRecognizer.State.began, .changed, .ended] {
            engine.applyPanUpdate(state: state, translation: .zero, velocity: CGPoint(x: 0, y: velocity),
                                  forced: false, isIndirect: false)
        }
    }

    func testAnInteractiveCatchPublishesTheBrakeBeforeTheEnd() {
        let engine = makeEngine(max: nil)
        var events: [String] = []
        var launched: ScrollFlight?
        var brake: ScrollFlight?
        engine.onFlightChanged = { flight in
            if let flight { launched = flight; events.append("flight") } else { events.append("end") }
        }
        engine.onFlightBraked = { brake = $0; events.append("brake") }
        fling(engine)
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertEqual(events, ["flight", "brake", "end"])
        guard let launched, let brake else { engine.tearDown(); return XCTFail("a flight and its brake") }
        XCTAssertEqual(brake.beginTime, launched.beginTime)
        XCTAssertLessThan(brake.trajectory.duration, launched.trajectory.duration)
        let cut = brake.trajectory.duration
        XCTAssertEqual(brake.trajectory.offset(at: cut * 0.5), launched.trajectory.offset(at: cut * 0.5), accuracy: 1e-9)
        engine.tearDown()
    }

    func testProgrammaticHaltsPublishNoBrake() {
        let engine = makeEngine(max: nil)
        var brakes = 0
        engine.onFlightBraked = { _ in brakes += 1 }
        fling(engine)
        engine.haltMotionInPlace()
        fling(engine)
        engine.setOffset(10)
        XCTAssertEqual(brakes, 0)
        engine.tearDown()
    }

    func testAReEmittedFlightPublishesASplicedTimelineOnItsNewClock() {
        let engine = makeEngine(max: 3000)
        var flights: [ScrollFlight] = []
        engine.onFlightChanged = { if let f = $0 { flights.append(f) } }
        fling(engine)
        guard let first = flights.first else { engine.tearDown(); return XCTFail("launched") }
        XCTAssertGreaterThan(first.settledOffset, 400.0, "non-vacuity: the new edge is on the path")
        engine.setEdges(min: 0, max: 400)
        let now = first.beginTime + 0.05
        engine.sampleTick(now: now)
        XCTAssertEqual(flights.count, 2, "re-emitted")
        let second = flights[1]
        XCTAssertEqual(second.timeline.state(at: now)[0], first.timeline.state(at: now)[0], accuracy: 0.01)
        XCTAssertEqual(second.timeline.finalState[0], 400.0)
        engine.tearDown()
    }
}
