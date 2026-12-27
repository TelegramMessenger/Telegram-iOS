import XCTest
@testable import TelegramCore

final class NetworkRulesTests: XCTestCase {
    func testCDNPartLengthRules() throws {
        try replay("network-rules") { input in
            return (input["parts"] as! [[String: String]]).map { part in
                cdnPartLengthIsAcceptable(
                    offset: Int64(part["offset"]!)!,
                    requestedLength: Int64(part["requestedLength"]!)!,
                    receivedLength: Int64(part["receivedLength"]!)!,
                    knownSize: part["knownSize"].map { Int64($0)! }
                )
            }
        }
    }
}
