import XCTest
import MTProtoRustEngineMapping

/// `MTEventKindUpdatesReset`: a session change names, with `MTUpdatesResetPending`, the engine ids of every request the
/// new session will answer, as little-endian `u64`s in the payload (launch sync time, Part 2).
final class RustEngineUpdatesResetMappingTests: XCTestCase {
    private func payload(_ ids: [UInt64]) -> Data {
        var data = Data()
        for id in ids {
            var value = id.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        return data
    }

    func testASessionChangeNamesItsPendingRequests() {
        XCTAssertEqual(rustEngineUpdatesResetPendingFlag, 1)
        XCTAssertEqual(rustEngineUpdatesResetPendingIds(flags: 1, payload: self.payload([2, 0x0102_0304_0506_0708])), [2, 0x0102_0304_0506_0708])
    }

    func testASessionChangeWithNothingPendingNamesAnEmptyList() {
        XCTAssertEqual(rustEngineUpdatesResetPendingIds(flags: 1, payload: nil), [])
        XCTAssertEqual(rustEngineUpdatesResetPendingIds(flags: 1, payload: Data()), [])
    }

    func testAResetWithoutTheFlagNamesNothing() {
        XCTAssertNil(rustEngineUpdatesResetPendingIds(flags: 0, payload: nil), "updatesTooLong, lost updates")
        XCTAssertNil(rustEngineUpdatesResetPendingIds(flags: 0, payload: self.payload([2])))
    }

    func testATruncatedIdIsDropped() {
        var data = self.payload([5])
        data.append(contentsOf: [1, 2, 3])
        XCTAssertEqual(rustEngineUpdatesResetPendingIds(flags: 1, payload: data), [5])
    }
}
