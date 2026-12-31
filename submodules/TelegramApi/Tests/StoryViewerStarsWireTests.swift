import Foundation
import XCTest
@testable import TelegramApi

final class StoryViewerStarsWireTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    // An unknown viewer row fails the whole answer, and the author's viewer list never loads.
    func testAViewerWhoSentStarsIsParsed() throws {
        let raw = bytes(
            // stories.storyViewsList: flags, count, views_count, forwards_count, reactions_count
            "c5 8f d7 59 00 00 00 00 01 00 00 00 01 00 00 00 00 00 00 00 00 00 00 00 " +
            // views: one storyView with flags.3
            "15 c4 b5 1c 01 00 00 00 " +
            "c1 bf 15 0f 08 00 00 00 05 00 00 00 00 00 00 00 10 27 00 00 03 00 00 00 00 00 00 00 " +
            // chats, users
            "15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00"
        )
        let answer = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.stories.StoryViewsList)
        guard case let .storyViewsList(list) = answer, case let .storyView(view)? = list.views.first else {
            return XCTFail("Unexpected answer")
        }
        XCTAssertEqual(view.userId, 5)
        XCTAssertEqual(view.date, 10000)
        XCTAssertNil(view.reaction)
        XCTAssertEqual(view.paidReactionCount, 3)
        let encoded = Buffer()
        answer.serialize(encoded, true)
        XCTAssertEqual(encoded.makeData(), raw)
    }
}
