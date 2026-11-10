import XCTest
import MTProtoRustEngineMapping

/// M8b's E-1: what `MTEventKindCompleted`'s flags say about how the request went out.
final class RustEngineCompletedMappingTests: XCTestCase {
    func testCompletedFlagsMapToResponseInfo() {
        XCTAssertEqual(rustEngineCompletedSentAgainFlag, 1)
        XCTAssertEqual(rustEngineCompletedChainedFlag, 2)
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 0, earlier: 0), 1, "one msg_id")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 1, earlier: 0), 2, "more than one msg_id")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 2, earlier: 0), 1)
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 0, earlier: 1), 2, "the host sent it to the engine again")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 1, earlier: 2), 4)
        XCTAssertFalse(rustEngineCompletedChained(flags: 0))
        XCTAssertFalse(rustEngineCompletedChained(flags: 1))
        XCTAssertTrue(rustEngineCompletedChained(flags: 2))
        XCTAssertTrue(rustEngineCompletedChained(flags: 3))
    }
}
