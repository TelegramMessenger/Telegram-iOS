import XCTest
import CoreGraphics
import DualRoundVideoModel

/// A message's shapes reach past its circle's square above and below it (a hexagon stands on a corner): the chat keeps
/// that much room there, or they draw over the messages around it.
final class DualRoundVideoOverhangTests: XCTestCase {
    private func metadata(_ inputs: [DualRoundVideoTimedInput], duration: Double = 4.0) -> DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: duration, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), inputs: inputs, reactions: [], flips: [])
    }

    private func pick(_ shape: DualRoundVideoShape, at time: Double, animated: Bool = true) -> DualRoundVideoTimedInput {
        return DualRoundVideoTimedInput(time: time, input: .setShape(shape, animated: animated))
    }

    /// The room a message in only `shapes` needs, from their reach (fractions of the circle's diameter).
    private func room(_ shapes: [DualRoundVideoShape]) -> (top: CGFloat, bottom: CGFloat) {
        let up = shapes.map { $0.profile.verticalReach.up }.max() ?? 1.0
        let down = shapes.map { $0.profile.verticalReach.down }.max() ?? 1.0
        return ((up - 1.0) / 2.0, (down - 1.0) / 2.0)
    }

    func testTheReachIsTheDrawnOutlines() {
        // y down, as the outline is drawn: the reach up is the path's top, the reach down its bottom (the circle's
        // where the outline keeps inside it: a heart's top, a squircle).
        for shape in DualRoundVideoShape.allCases {
            let reach = shape.profile.verticalReach
            let bounds = shape.profile.path(center: .zero, radius: 100.0).boundingBoxOfPath
            XCTAssertEqual(reach.up, max(1.0, -bounds.minY / 100.0), accuracy: 0.01, "\(shape) up")
            XCTAssertEqual(reach.down, max(1.0, bounds.maxY / 100.0), accuracy: 0.01, "\(shape) down")
        }
    }

    func testAHexagonReachesAsFarUpAsDownPastTheCircle() {
        let reach = DualRoundVideoShape.hexagon.profile.verticalReach
        XCTAssertGreaterThan(reach.up, 1.04)
        XCTAssertEqual(reach.up, reach.down, accuracy: 0.005)
        XCTAssertEqual(DualRoundVideoShape.circle.profile.verticalReach.up, 1.0)
        XCTAssertEqual(DualRoundVideoShape.circle.profile.verticalReach.down, 1.0)
    }

    func testAMessageInTheCircleNeedsNoRoom() {
        let messages = [
            self.metadata([]),
            self.metadata([self.pick(.circle, at: 0.5)]),
            self.metadata([DualRoundVideoTimedInput(time: 0.2, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil))])
        ]
        for message in messages {
            XCTAssertEqual(message.overhang.top, 0.0)
            XCTAssertEqual(message.overhang.bottom, 0.0)
        }
    }

    func testRoomForEveryShapeTheMessageShows() {
        let overhang = self.metadata([self.pick(.heart, at: 0.5), self.pick(.hexagon, at: 1.5), self.pick(.circle, at: 3.0)]).overhang
        let expected = self.room([.heart, .hexagon])
        XCTAssertEqual(overhang.top, expected.top, accuracy: 0.0001)
        XCTAssertEqual(overhang.bottom, expected.bottom, accuracy: 0.0001)
        XCTAssertGreaterThan(overhang.top, 0.02)
    }

    func testTheShapeTheMessageStartsInCounts() {
        // Picked before recording began (the last shape used), or where a part recorded after a stop begins.
        let picked = self.metadata([self.pick(.hexagon, at: -3.0, animated: false)]).overhang
        XCTAssertEqual(picked.top, self.room([.hexagon]).top, accuracy: 0.0001)
        let reset = self.metadata([DualRoundVideoTimedInput(time: 2.0, input: .reset(DualRoundVideoState(mainCamera: .front, isDualEnabled: false), shape: .hexagon, corner: .topRight))]).overhang
        XCTAssertEqual(reset.bottom, self.room([.hexagon]).bottom, accuracy: 0.0001)
    }

    func testAShapeLeftWellBeforeTheStartDoesNotCount() {
        // A cut message keeps the picks before its start: one the outline had settled out of by then is never seen.
        let settled = self.metadata([self.pick(.hexagon, at: -6.0), self.pick(.circle, at: -3.0)]).overhang
        XCTAssertEqual(settled.top, 0.0)
        XCTAssertEqual(settled.bottom, 0.0)
        // One it may still be morphing out of at the start is.
        let leaving = self.metadata([self.pick(.hexagon, at: -6.0), self.pick(.circle, at: -0.3)]).overhang
        XCTAssertEqual(leaving.top, self.room([.hexagon]).top, accuracy: 0.0001)
        // Picks past the end are not shown either.
        let late = self.metadata([self.pick(.hexagon, at: 5.0)], duration: 4.0).overhang
        XCTAssertEqual(late.top, 0.0)
    }

    func testNoOutlineThePlayerDrawsReachesPastTheRoom() {
        let metadata = self.metadata([self.pick(.heart, at: -0.3), self.pick(.hexagon, at: 1.0), self.pick(.squircle, at: 2.0), self.pick(.circle, at: 3.0)])
        let overhang = metadata.overhang
        let replay = metadata.makeReplay()
        var highest: CGFloat = 0.0
        var lowest: CGFloat = 0.0
        for frame in 0 ... 240 {
            let reach = replay.layout(at: Double(frame) / 60.0).shape.verticalReach
            // A morph's bounce goes a little past its shape for a moment (at most 0.03 of the radius past the room the
            // shapes have at rest): the spacing between messages takes that.
            XCTAssertLessThanOrEqual((reach.up - 1.0) / 2.0, overhang.top + 0.015 + 0.0001, "frame \(frame)")
            XCTAssertLessThanOrEqual((reach.down - 1.0) / 2.0, overhang.bottom + 0.015 + 0.0001, "frame \(frame)")
            highest = max(highest, (reach.up - 1.0) / 2.0)
            lowest = max(lowest, (reach.down - 1.0) / 2.0)
        }
        // And the shapes do take the room.
        XCTAssertGreaterThanOrEqual(highest, overhang.top - 0.001)
        XCTAssertGreaterThanOrEqual(lowest, overhang.bottom - 0.001)
    }
}
