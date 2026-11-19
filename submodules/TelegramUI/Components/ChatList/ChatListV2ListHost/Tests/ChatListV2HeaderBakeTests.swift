import XCTest
import UIKit
import CoreList
import ChatListV2Model
import ChatListV2ListHost

final class ChatListV2HeaderBakeTests: XCTestCase {
    private final class FakeHeader {
        let root = CALayer()
        let child = CALayer()
        var late: CALayer?
        var base: CGFloat = 100.0
        var declines = false
        var addsLateLayerBelow: CGFloat?
        var calls: [(CGFloat, ChatListV2HeaderBake.PassMode)] = []

        init() {
            self.root.addSublayer(self.child)
        }

        func pass(_ offset: CGFloat, _ mode: ChatListV2HeaderBake.PassMode) -> Bool {
            self.calls.append((offset, mode))
            if self.declines {
                return false
            }
            if mode == .events {
                return true
            }
            self.child.position = CGPoint(x: 10.0, y: self.base - min(offset, 54.0))
            if let threshold = self.addsLateLayerBelow, offset < threshold, self.late == nil {
                let late = CALayer()
                late.position = CGPoint(x: 1.0, y: 2.0)
                self.root.addSublayer(late)
                self.late = late
            }
            return true
        }

        func count(_ mode: ChatListV2HeaderBake.PassMode) -> Int {
            return self.calls.filter { $0.1 == mode }.count
        }
    }

    private func makeBake(_ header: FakeHeader) -> ChatListV2HeaderBake {
        return ChatListV2HeaderBake(
            root: header.root,
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            pass: { [header] offset, mode in header.pass(offset, mode) }
        )
    }

    private func timeline(_ offsets: [CGFloat], step: Double = 0.1, beginTime: CFTimeInterval = 100.0) -> MotionTimeline {
        return MotionTimeline(beginTime: beginTime, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0.offset) * step, channels: [$0.element]) })
    }

    private func positionAnimation(_ layer: CALayer) -> CAKeyframeAnimation? {
        return layer.animation(forKey: MotionFollowerSet.key(for: "position")) as? CAKeyframeAnimation
    }

    private func ys(_ animation: CAKeyframeAnimation?) -> [CGFloat] {
        return (animation?.values as? [NSValue])?.map { $0.cgPointValue.y } ?? []
    }

    func test_bake_recordsEveryVertexWithKinkInserted() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]))
        XCTAssertTrue(bake.isBaked)
        let values = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(values.count, 7)
        XCTAssertEqual(values[2], 46.0, accuracy: 0.001)
        XCTAssertEqual(values, [46, 46, 46, 60, 100, 120, 100])
        XCTAssertEqual(bake.timeline?.vertices.count, 7)
        // The model is parked at the final state.
        XCTAssertEqual(header.child.position.y, 100.0, accuracy: 0.001)
    }

    func test_bake_passesOncePerRunOfEqualInputs() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 90, 60, 40]))
        XCTAssertEqual(header.count(.record), 2)
    }

    func test_bake_aboveTheFoldRecordsNothing() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([300, 200, 120]))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.count(.record), 0)
        XCTAssertEqual(header.count(.apply), 1)
        XCTAssertEqual(header.calls.last?.0, 120)
    }

    func test_bake_layerCreatedMidRecordingIsHiddenBefore() {
        let header = FakeHeader()
        header.addsLateLayerBelow = 10.0
        let bake = self.makeBake(header)
        bake.bake(self.timeline([60, 30, 5, 0]))
        guard let late = header.late else {
            XCTFail("no late layer")
            return
        }
        let hidden = late.animation(forKey: MotionFollowerSet.key(for: "hidden")) as? CAKeyframeAnimation
        XCTAssertEqual((hidden?.values as? [NSNumber])?.map(\.boolValue), [true, true, true, false, false])
        XCTAssertFalse(late.isHidden)
    }

    func test_brake_installsTheBrakedTimeline() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]))
        bake.brake(to: self.timeline([120, 80, 40, 30]))
        XCTAssertTrue(bake.isBaked)
        XCTAssertEqual(bake.timeline?.vertices.map { $0.channels[0] }, [120, 80, 54, 40, 30])
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)).last ?? 0.0, 70.0, accuracy: 0.001)
    }

    func test_settle_atTheFinalStateKeepsTheBake() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]))
        bake.settle(at: 0.0)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNotNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.calls.last?.0, 0.0)
        XCTAssertTrue(header.calls.last?.1 == .apply)
    }

    func test_settle_elsewhereRemovesTheBake() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]))
        bake.settle(at: 30.0)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.child.position.y, 70.0, accuracy: 0.001)
    }

    func test_tick_runsEventsAtTheTimelineState() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([60, 0], step: 1.0, beginTime: 100.0))
        bake.tick(at: 100.5)
        XCTAssertTrue(header.calls.last?.1 == .events)
        XCTAssertEqual(header.calls.last?.0 ?? 0.0, 30.0, accuracy: 0.001)
    }

    func test_rebake_recordsWithTheCurrentPass() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]))
        header.base = 200.0
        bake.rebake()
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)).last ?? 0.0, 200.0, accuracy: 0.001)
    }

    func test_declinedPassBakesNothing() {
        let header = FakeHeader()
        header.declines = true
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
    }

    func test_excludedSubtreeIsNotCaptured() {
        let header = FakeHeader()
        let inner = CALayer()
        let innerChild = CALayer()
        inner.addSublayer(innerChild)
        header.root.addSublayer(inner)
        let bake = ChatListV2HeaderBake(
            root: header.root,
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            excludedSubtrees: { [inner] },
            pass: { [header] offset, mode in
                // The excluded layer's own frame is recorded; what is inside it is not.
                inner.position = CGPoint(x: 0.0, y: offset)
                innerChild.position = CGPoint(x: 0.0, y: offset)
                return header.pass(offset, mode)
            }
        )
        bake.bake(self.timeline([120, 80, 40, 0]))
        XCTAssertNotNil(self.positionAnimation(inner))
        XCTAssertNil(self.positionAnimation(innerChild))
        XCTAssertNotNil(self.positionAnimation(header.child))
    }

    func test_lastCostIsReported() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]))
        XCTAssertEqual(bake.lastCost?.vertices, 7)
        XCTAssertEqual(bake.lastCost?.passes, 5)
        XCTAssertGreaterThanOrEqual(bake.lastCost?.milliseconds ?? -1.0, 0.0)
        // The main thread's own CPU time: what the budget measures, whatever else the machine runs.
        XCTAssertGreaterThan(bake.lastCost?.cpuMilliseconds ?? -1.0, 0.0)
        XCTAssertLessThanOrEqual(bake.lastCost?.cpuMilliseconds ?? 1.0e9, (bake.lastCost?.milliseconds ?? 0.0) + 1.0)
        // Where it went: the passes, the captures, the install (main-thread CPU).
        guard let breakdown = bake.lastCostBreakdown else {
            XCTFail("no breakdown")
            return
        }
        XCTAssertGreaterThan(breakdown.pass, 0.0)
        XCTAssertGreaterThan(breakdown.capture, 0.0)
        XCTAssertGreaterThanOrEqual(breakdown.install, 0.0)
        XCTAssertLessThanOrEqual(breakdown.pass + breakdown.capture + breakdown.install, (bake.lastCost?.cpuMilliseconds ?? 0.0) + 0.5)
    }
}
