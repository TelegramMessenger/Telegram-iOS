import XCTest
import MTProtoRustEngineMapping

/// E-1: what `MTEventKindCompleted`'s flags and integers say about how the request went out.
final class RustEngineCompletedMappingTests: XCTestCase {
    func testCompletedFlagsMapToResponseInfo() {
        XCTAssertEqual(rustEngineCompletedSentAgainFlag, 1)
        XCTAssertEqual(rustEngineCompletedChainedFlag, 2)
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 0, earlier: 0), 1, "one msg_id")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 1, earlier: 0), 2, "more than one msg_id")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 2, earlier: 0), 1)
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 0, earlier: 1), 2, "the host sent it to the engine again")
        XCTAssertEqual(rustEngineCompletedTransmissions(flags: 1, earlier: 2), 4)
    }

    /// `integer2` is the msg_id the answered send's invokeAfterMsg named, taken only with `MTCompletedChained`.
    func testTheChainTargetIsTakenOnlyWhenChained() {
        XCTAssertEqual(rustEngineCompletedChainedTo(flags: 0, messageId: 0), 0)
        XCTAssertEqual(rustEngineCompletedChainedTo(flags: 2, messageId: 7_000_000_004), 7_000_000_004)
        XCTAssertEqual(rustEngineCompletedChainedTo(flags: 3, messageId: 7_000_000_004), 7_000_000_004)
        XCTAssertEqual(rustEngineCompletedChainedTo(flags: 1, messageId: 7_000_000_004), 0, "a target without the chained bit")
    }
}
