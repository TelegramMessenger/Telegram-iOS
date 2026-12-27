import XCTest
@testable import TelegramCore

final class SuggestedPostContracts: XCTestCase {
    func testSuggestedPostStorageAndAPI() throws {
        try replay("suggested-post", evaluate: observeSuggestedPost)
    }
}
