import XCTest
import UIKit
@testable import CoreList

/// The page's motion baked into the header (`ProfilePageMotion`, Settings v2 plan 1 Task 5): the orchestration plan 3
/// left in the profile's screen view, on synthetic flights and a synthetic photo spring.
final class ProfilePageMotionTests: XCTestCase {
    private final class Surface: ProfilePageMotionSurface {
        var offset: CGFloat = 0.0
        var isDragging = false
        var now: CFTimeInterval = 10.0

        func layerNow() -> CFTimeInterval {
            return self.now
        }

        var clockLayer: CALayer? {
            return nil
        }
    }

    private final class Expand: ProfilePageExpandChannel {
        var isRunning = false
        var value: CGFloat = 0.0
        var velocity: CGFloat = 0.0
        var target: CGFloat = 0.0
        var spring: ScrollSpring?
    }

    private final class Stub {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var recorded = 0
        var applied = 0
        var lastWasApply = false

        func pass(_ state: ProfileMotionState, _ writer: ProfileMotionWriter, _ afterLayout: Bool) {
            if writer.isRecording {
                self.recorded += 1
            }
            if writer.isApplying {
                self.applied += 1
            }
            self.lastWasApply = writer.isApplying
            writer.center(self.view, CGPoint(x: 0, y: state.offset))
            writer.alpha(self.view, state.expand)
        }
    }

    private struct Fixture {
        let motion: ProfilePageMotion
        let surface: Surface
        let expand: Expand
        let stub: Stub
    }

    private func make() -> Fixture {
        let surface = Surface()
        let expand = Expand()
        let stub = Stub()
        let motion = ProfilePageMotion(surface: surface, expand: expand, pass: stub.pass)
        return Fixture(motion: motion, surface: surface, expand: expand, stub: stub)
    }

    private func flight(_ offsets: [CGFloat], arrivalVelocity: CGFloat? = nil) -> ProfilePageFlight {
        let timeline = MotionTimeline(beginTime: 10.0, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0) * 0.1, channels: [$1]) })
        return ProfilePageFlight(timeline: timeline, arrivalVelocity: arrivalVelocity)
    }

    func testAFlightBakesThePassOnItsTimeline() {
        let f = self.make()
        f.motion.flightChanged(self.flight([0, 10, 20]))
        XCTAssertTrue(f.motion.isBaked)
        XCTAssertGreaterThanOrEqual(f.stub.recorded, 3)
    }

    func testAFlightThatRunsToItsRestReportsItsArrival() {
        let f = self.make()
        var landed: [CGFloat?] = []
        f.motion.onLanded = { landed.append($0) }
        f.motion.flightChanged(self.flight([0, 10, 20], arrivalVelocity: 0.8))
        f.surface.offset = 20
        f.motion.flightChanged(nil)
        XCTAssertEqual(landed.count, 1)
        XCTAssertEqual(landed.first ?? nil, 0.8)
    }

    func testAFlightEndingAwayFromItsRestReportsNoArrival() {
        let f = self.make()
        var landed: [CGFloat?] = []
        f.motion.onLanded = { landed.append($0) }
        f.motion.flightChanged(self.flight([0, 10, 20], arrivalVelocity: 0.8))
        f.surface.offset = 12
        f.motion.flightChanged(nil)
        XCTAssertTrue(landed.isEmpty)
    }

    func testABrakedFlightReportsNoArrivalAndIsLeftToFinish() {
        let f = self.make()
        var landed: [CGFloat?] = []
        var removed: [Bool] = []
        f.motion.onLanded = { landed.append($0) }
        f.motion.onRemove = { removed.append($0) }
        f.motion.flightChanged(self.flight([0, 10, 20]))
        f.motion.flightBraked(self.flight([0, 10, 15]))
        f.surface.offset = 15
        f.motion.flightChanged(nil)
        XCTAssertTrue(landed.isEmpty)
        XCTAssertEqual(removed, [true], "the cut plays on to the stop")
        XCTAssertNotNil(f.stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
    }

    func testNothingBakesWhileHeld() {
        let f = self.make()
        f.motion.isHeld = { true }
        f.motion.flightChanged(self.flight([0, 10, 20]))
        XCTAssertFalse(f.motion.isBaked)
        XCTAssertEqual(f.stub.recorded, 0)
    }

    func testADragEndsTheBakeAtTheNextApply() {
        let f = self.make()
        var removed: [Bool] = []
        f.motion.onRemove = { removed.append($0) }
        f.motion.flightChanged(self.flight([0, 10, 20]))
        f.surface.isDragging = true
        f.motion.apply(afterLayout: false)
        XCTAssertFalse(f.motion.isBaked)
        XCTAssertEqual(removed, [false])
        XCTAssertTrue(f.stub.lastWasApply)
    }

    func testALayoutRecordsTheRunningBakeAgain() {
        let f = self.make()
        f.motion.flightChanged(self.flight([0, 10, 20]))
        let recorded = f.stub.recorded
        f.motion.apply(afterLayout: true)
        XCTAssertTrue(f.motion.isBaked)
        XCTAssertEqual(f.stub.recorded - recorded, 3)
    }

    func testARecordAfterALayoutIsAnnouncedBeforeItsPasses() {
        // The cards' cache is cleared then (a card left out of a recording must show what the new pass would sample).
        let f = self.make()
        f.motion.flightChanged(self.flight([0, 10, 20]))
        var recordedAtAnnouncement: [Int] = []
        f.motion.onPassInputsChanged = { recordedAtAnnouncement.append(f.stub.recorded) }
        let recorded = f.stub.recorded
        f.motion.apply(afterLayout: true)
        XCTAssertEqual(recordedAtAnnouncement, [recorded], "once, before the re-record's passes")
        f.motion.inputsChanged()
        XCTAssertEqual(recordedAtAnnouncement, [recorded, recorded + 3], "an input changed outside a layout too")
    }

    func testThePhotosSpringIsBakedAloneWithTheOffsetHeld() {
        let f = self.make()
        f.expand.isRunning = true
        f.expand.value = 0.0
        f.expand.target = 1.0
        f.expand.spring = ScrollSpring(duration: 0.5, bounce: 0.0)
        f.motion.photoMotionChanged()
        XCTAssertTrue(f.motion.isBaked)
        f.expand.isRunning = false
        f.motion.frame()
        XCTAssertFalse(f.motion.isBaked)
    }
}
