import XCTest
import MTProtoRustEngineMapping

/// B3: the pure rules of a live engine switch's drain.
final class RustEngineDrainMappingTests: XCTestCase {
    func testTheReleasedFlagSaysWhetherTheRequestMayHaveRun() {
        XCTAssertTrue(rustEngineReleasedMayHaveRun(flags: 1))
        XCTAssertTrue(rustEngineReleasedMayHaveRun(flags: 3), "other bits are ignored")
        XCTAssertFalse(rustEngineReleasedMayHaveRun(flags: 0))
        XCTAssertFalse(rustEngineReleasedMayHaveRun(flags: 2))
        XCTAssertEqual(rustEngineReleasedMayHaveRunFlag, 1)
    }

    func testOnlyTheEnginesTemporaryKeysLeaveTheContextWithIt() {
        XCTAssertTrue(rustEngineMadeTemporaryKey(attributes: [rustEngineBoundToAttribute: NSNumber(value: 42)]))
        XCTAssertFalse(rustEngineMadeTemporaryKey(attributes: ["apiInitializationHash": "h"]), "legacy transport's own key stays")
        XCTAssertFalse(rustEngineMadeTemporaryKey(attributes: nil))
    }

    func testYoungKeyReportsAreIgnored() {
        XCTAssertEqual(rustEnginePermanentKeyReportAction(keyAge: 1.0, immunity: 60.0), .keepYoungKey)
        XCTAssertEqual(rustEnginePermanentKeyReportAction(keyAge: 61.0, immunity: 60.0), .handle)
    }
}
