import XCTest
@testable import TelegramCore

final class ReplyRecordContracts: XCTestCase {
    func testReplyPersistence() throws {
        try replay("reply-record", evaluate: observeReplyRecord)
    }
}
