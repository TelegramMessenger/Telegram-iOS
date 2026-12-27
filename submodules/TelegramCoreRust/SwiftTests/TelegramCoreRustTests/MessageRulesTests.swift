import XCTest
@testable import TelegramCore

final class MessageRulesTests: XCTestCase {
    func testVoiceTranscriptionSearch() throws {
        try replay("message-rules", evaluate: observeVoiceTranscriptionSearch)
    }

    func observeVoiceTranscriptionSearch(_ input: [String: Any]) throws -> Any {
        let text = try XCTUnwrap(input["text"] as? String)
        let query = try XCTUnwrap(input["query"] as? String)
        return transcriptionMatchesSearchQuery(text, query: query)
    }
}
