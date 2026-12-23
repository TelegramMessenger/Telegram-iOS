import XCTest
import MotionBake

/// `motionBakeInsertingKinkVertices`: a vertex where the path crosses a kink of the recorded pose (moved from chat list
/// v2's model tests with the recording).
final class MotionBakeKinkTests: XCTestCase {
    func test_kinks_insertedAtCrossings() {
        let out = motionBakeInsertingKinkVertices([MotionBakeVertex(t: 0, offset: 120), MotionBakeVertex(t: 0.01, offset: 20)], kinks: [54, 0])
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[1].offset, 54)
        XCTAssertEqual(out[1].t, 0.0066, accuracy: 1e-9)
    }

    func test_kinks_bothDirectionsAndNoDuplicates() {
        let out = motionBakeInsertingKinkVertices([
            MotionBakeVertex(t: 0, offset: 10),
            MotionBakeVertex(t: 1, offset: -10),
            MotionBakeVertex(t: 2, offset: 0),
            MotionBakeVertex(t: 3, offset: 60)
        ], kinks: [54, 0])
        XCTAssertEqual(out.map(\.offset), [10, 0, -10, 0, 54, 60])
        XCTAssertEqual(out.map(\.t), out.map(\.t).sorted())
    }

    func test_kinks_severalBetweenOneVertexPairInOrder() {
        let out = motionBakeInsertingKinkVertices([MotionBakeVertex(t: 0, offset: 100), MotionBakeVertex(t: 1, offset: -100)], kinks: [54, 0, -65])
        XCTAssertEqual(out.map(\.offset), [100, 54, 0, -65, -100])
        XCTAssertEqual(out.map(\.t), out.map(\.t).sorted())
    }
}
