import XCTest
import UIKit
@testable import CoreListDemo

/// A host's layer writes recorded at every vertex of a timeline (the profile's header pass, run once per vertex) and
/// installed as one keyframe animation per key that changes, on the timeline's own vertices and clock.
final class MotionRecordingTests: XCTestCase {
    private func timeline(_ ts: [TimeInterval], beginTime: CFTimeInterval = 10.0) -> MotionTimeline {
        MotionTimeline(beginTime: beginTime, vertices: ts.enumerated().map { MotionTimeline.Vertex(t: $1, channels: [CGFloat($0) * 10.0]) })
    }

    private func installed(_ layer: CALayer, _ keyPath: String) -> CAKeyframeAnimation? {
        layer.animation(forKey: MotionFollowerSet.key(for: keyPath)) as? CAKeyframeAnimation
    }

    func testInstallBakesAChangingKeyOnTheTimelinesVertices() {
        let layer = CALayer()
        let t = timeline([0.0, 0.1, 0.4])
        let recording = MotionRecording(timeline: t)
        for i in 0 ..< 3 {
            recording.record(layer, keyPath: "position", .point(CGPoint(x: 1, y: CGFloat(i) * 5.0)), at: i)
        }
        recording.install()
        guard let anim = installed(layer, "position") else { return XCTFail("installed") }
        XCTAssertEqual((anim.values as? [NSValue] ?? []).map(\.cgPointValue), [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 5), CGPoint(x: 1, y: 10)])
        XCTAssertEqual((anim.keyTimes ?? []).map(\.doubleValue), [0.0, 0.25, 1.0])
        XCTAssertEqual(anim.beginTime, 10.0)
        XCTAssertEqual(anim.duration, 0.4)
        XCTAssertEqual(anim.calculationMode, .linear)
        XCTAssertFalse(anim.isAdditive)
        XCTAssertEqual(layer.position, CGPoint(x: 1, y: 10), "the model parked at the final value")
    }

    func testAConstantKeyOnlyParksTheModel() {
        let layer = CALayer()
        let recording = MotionRecording(timeline: timeline([0.0, 0.2]))
        recording.record(layer, keyPath: "opacity", .scalar(0.5), at: 0)
        recording.record(layer, keyPath: "opacity", .scalar(0.5), at: 1)
        recording.install()
        XCTAssertNil(installed(layer, "opacity"))
        XCTAssertEqual(layer.opacity, 0.5)
    }

    func testHiddenIsDiscrete() {
        let layer = CALayer()
        let recording = MotionRecording(timeline: timeline([0.0, 0.1, 0.2]))
        recording.record(layer, keyPath: "hidden", .scalar(0), at: 0)
        recording.record(layer, keyPath: "hidden", .scalar(1), at: 1)
        recording.record(layer, keyPath: "hidden", .scalar(1), at: 2)
        recording.install()
        guard let anim = installed(layer, "hidden") else { return XCTFail("installed") }
        XCTAssertEqual(anim.calculationMode, .discrete)
        XCTAssertTrue(layer.isHidden)
    }

    func testAKeyMissingAVertexIsSkipped() {
        let layer = CALayer()
        let recording = MotionRecording(timeline: timeline([0.0, 0.1, 0.2]))
        recording.record(layer, keyPath: "opacity", .scalar(0.2), at: 0)
        recording.record(layer, keyPath: "opacity", .scalar(0.8), at: 2)
        recording.install()
        XCTAssertNil(installed(layer, "opacity"))
        XCTAssertEqual(layer.opacity, 1.0, "untouched")
    }

    func testTruncatedKeepsTheSharedVertices() {
        let layer = CALayer()
        let full = timeline([0.0, 0.1, 0.2, 0.3])
        let recording = MotionRecording(timeline: full)
        for i in 0 ..< 4 {
            recording.record(layer, keyPath: "opacity", .scalar(CGFloat(i) * 0.25), at: i)
        }
        let braked = full.truncated(at: 10.15)
        XCTAssertEqual(braked.vertices.count, 3)
        let cut = recording.truncated(to: braked)
        cut.install()
        XCTAssertNil(installed(layer, "opacity"), "the stop's vertex is not recorded yet: nothing installs")
        cut.record(layer, keyPath: "opacity", .scalar(0.375), at: 2)
        cut.install()
        guard let anim = installed(layer, "opacity") else { return XCTFail("installed") }
        XCTAssertEqual((anim.values as? [NSNumber] ?? []).map(\.doubleValue), [0.0, 0.25, 0.375])
        XCTAssertEqual(anim.duration, 0.15, accuracy: 1e-12)
        XCTAssertEqual(layer.opacity, 0.375)
    }

    func testRemoveTakesOffItsAnimations() {
        let layer = CALayer()
        let recording = MotionRecording(timeline: timeline([0.0, 0.2]))
        recording.record(layer, keyPath: "opacity", .scalar(0.0), at: 0)
        recording.record(layer, keyPath: "opacity", .scalar(1.0), at: 1)
        recording.install()
        XCTAssertNotNil(installed(layer, "opacity"))
        recording.remove()
        XCTAssertNil(installed(layer, "opacity"))
    }

    func testAReinstallReplacesTheAnimation() {
        let layer = CALayer()
        let first = MotionRecording(timeline: timeline([0.0, 0.2]))
        first.record(layer, keyPath: "opacity", .scalar(0.0), at: 0)
        first.record(layer, keyPath: "opacity", .scalar(1.0), at: 1)
        first.install()
        let second = MotionRecording(timeline: timeline([0.0, 0.2]))
        second.record(layer, keyPath: "opacity", .scalar(0.0), at: 0)
        second.record(layer, keyPath: "opacity", .scalar(0.5), at: 1)
        second.install()
        guard let anim = installed(layer, "opacity") else { return XCTFail("installed") }
        XCTAssertEqual((anim.values as? [NSNumber] ?? []).map(\.doubleValue), [0.0, 0.5])
        XCTAssertEqual(layer.animationKeys()?.filter { $0.hasPrefix("coreListMotion.") }.count, 1)
    }
}
