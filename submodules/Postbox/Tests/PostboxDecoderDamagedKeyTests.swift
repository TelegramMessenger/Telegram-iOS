import Foundation
import XCTest
@testable import Postbox

/// The length before a key is one signed byte. A negative one in damaged data ends the search for a key, as every other
/// malformed length does. Followed backwards, it would lead the search over the same bytes forever.
final class PostboxDecoderDamagedKeyTests: XCTestCase {
    func testANegativeKeyLengthEndsTheSearch() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(7, forKey: "a")
        encoder.encodeNil(forKey: "n")
        // This length leads back to the type of the nil value.
        let data = encoder.makeData() + Data([UInt8(bitPattern: -2)])

        // On another thread, so that a search without an end fails the test instead of stopping it.
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
            XCTAssertNil(decoder.decodeOptionalInt32ForKey("b"))
            XCTAssertFalse(decoder.containsKey("b"))
            XCTAssertEqual(decoder.decodeOptionalInt32ForKey("a"), 7)
            finished.signal()
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 10.0), .success, "the search has no end")
    }
}
