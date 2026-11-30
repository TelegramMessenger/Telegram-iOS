import XCTest
import UIKit
@testable import CoreList

/// The header pass's writer (plan 3): applies at once (a drag, a layout), records the layer values at a timeline vertex
/// (a bake), or runs only the pass's events (a tick during a baked motion).
final class ProfileMotionWriterTests: XCTestCase {
    private func recording(vertices: Int = 2) -> MotionRecording {
        MotionRecording(timeline: MotionTimeline(beginTime: 10.0, vertices: (0 ..< vertices).map { MotionTimeline.Vertex(t: Double($0) * 0.1, channels: [CGFloat($0)]) }), clock: nil)
    }

    func testApplyWritesTheViews() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var events = 0
        let writer = ProfileMotionWriter(.apply)
        writer.center(view, CGPoint(x: 50, y: 60))
        writer.alpha(view, 0.5)
        writer.transform(view, CGAffineTransform(scaleX: 2, y: 2))
        writer.hidden(view, true)
        writer.event { events += 1 }
        XCTAssertEqual(view.center, CGPoint(x: 50, y: 60))
        XCTAssertEqual(view.alpha, 0.5)
        XCTAssertEqual(view.transform, CGAffineTransform(scaleX: 2, y: 2))
        XCTAssertTrue(view.isHidden)
        XCTAssertEqual(events, 1)
        XCTAssertFalse(writer.isRecording)
    }

    func testRecordWritesNothingAndRecordsTheLayerValues() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let shape = CAShapeLayer()
        let gradient = CAGradientLayer()
        var events = 0
        let recording = self.recording()
        for vertex in 0 ..< 2 {
            let writer = ProfileMotionWriter(.record(recording, vertex: vertex))
            XCTAssertTrue(writer.isRecording)
            let k = CGFloat(vertex + 1)
            writer.center(view, CGPoint(x: 10 * k, y: 20 * k))
            writer.alpha(view, 0.25 * k)
            writer.transform(view, CGAffineTransform(scaleX: k, y: k))
            writer.path(shape, CGPath(rect: CGRect(x: 0, y: 0, width: k, height: k), transform: nil))
            writer.colors(gradient, [UIColor(white: 0.1 * k, alpha: 1).cgColor, UIColor.red.cgColor])
            writer.event { events += 1 }
        }
        XCTAssertEqual(view.center, CGPoint(x: 5, y: 5), "nothing written during the recording")
        XCTAssertEqual(events, 0, "no events while recording")
        recording.install()
        XCTAssertEqual(view.layer.position, CGPoint(x: 20, y: 40))
        XCTAssertEqual(view.layer.opacity, 0.5)
        XCTAssertTrue(CATransform3DEqualToTransform(view.layer.transform, CATransform3DMakeAffineTransform(CGAffineTransform(scaleX: 2, y: 2))))
        XCTAssertNotNil(view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
        XCTAssertNotNil(view.layer.animation(forKey: MotionFollowerSet.key(for: "opacity")))
        XCTAssertNotNil(shape.animation(forKey: MotionFollowerSet.key(for: "path")))
        XCTAssertNotNil(gradient.animation(forKey: MotionFollowerSet.key(for: "colors")))
    }

    func testAFrameRecordsPositionAndBounds() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let recording = self.recording()
        for vertex in 0 ..< 2 {
            ProfileMotionWriter(.record(recording, vertex: vertex)).frame(view, CGRect(x: 0, y: CGFloat(vertex) * 100, width: 200, height: 150))
        }
        recording.install()
        XCTAssertEqual(view.layer.position, CGPoint(x: 100, y: 175))
        XCTAssertEqual(view.layer.bounds.size, CGSize(width: 200, height: 150))
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 100, width: 200, height: 150))
    }

    func testABoundsOriginKeepsTheSize() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let recording = self.recording()
        for vertex in 0 ..< 2 {
            ProfileMotionWriter(.record(recording, vertex: vertex)).boundsOriginY(view, CGFloat(vertex) * -40)
        }
        recording.install()
        XCTAssertEqual(view.bounds, CGRect(x: 0, y: -40, width: 300, height: 400))
    }

    func testABoundsOriginAppliesAtOnceAndNotForEvents() {
        // The header's carry (2026-11-22): its frame stays the layout's whatever the origin.
        let view = UIView(frame: CGRect(x: 0, y: 50, width: 300, height: 400))
        ProfileMotionWriter(.apply).boundsOriginY(view, -120)
        XCTAssertEqual(view.bounds, CGRect(x: 0, y: -120, width: 300, height: 400))
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 50, width: 300, height: 400))
        ProfileMotionWriter(.events).boundsOriginY(view, -10)
        XCTAssertEqual(view.bounds.minY, -120, "a tick of a baked motion writes nothing")
    }

    func testHiddenRecordsADiscreteKey() {
        let view = UIView()
        let recording = self.recording()
        ProfileMotionWriter(.record(recording, vertex: 0)).hidden(view, false)
        ProfileMotionWriter(.record(recording, vertex: 1)).hidden(view, true)
        recording.install()
        XCTAssertTrue(view.isHidden)
        XCTAssertEqual((view.layer.animation(forKey: MotionFollowerSet.key(for: "hidden")) as? CAKeyframeAnimation)?.calculationMode, .discrete)
    }

    func testEventsWriteNothingAndRunTheEvents() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var events = 0
        let writer = ProfileMotionWriter(.events)
        writer.center(view, CGPoint(x: 50, y: 60))
        writer.alpha(view, 0.5)
        writer.hidden(view, true)
        writer.event { events += 1 }
        XCTAssertEqual(view.center, CGPoint(x: 5, y: 5))
        XCTAssertEqual(view.alpha, 1.0)
        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(events, 1)
    }
}
