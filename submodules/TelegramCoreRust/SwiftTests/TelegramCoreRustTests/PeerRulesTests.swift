import XCTest
@testable import TelegramCore

final class PeerRulesTests: XCTestCase {
    func testAddressNameFormat() throws {
        try replay("peer-rules") { input in
            let name = try XCTUnwrap(input["name"] as? String)
            let result: AddressNameFormatError?
            if let canEmpty = input["canEmpty"] as? Bool {
                result = _internal_checkAddressNameFormat(name, canEmpty: canEmpty)
            } else {
                result = _internal_checkAddressNameFormat(name)
            }
            if let result {
                return String(describing: result)
            }
            return NSNull()
        }
    }
}
