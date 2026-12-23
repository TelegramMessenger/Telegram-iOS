import Foundation
import XCTest
@testable import TelegramApi

/// `feed.getSponsoredMessages` (layer 236): the News feeds' ads, For you's with `for_you`, Added's without; the answer's
/// `first_after_posts` (new in layer 236) places the first ad.
final class FeedSponsoredMessagesWireTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    func testGetSponsoredMessagesForYouSetsItsFlag() {
        let (_, forYou, _) = Api.functions.feed.getSponsoredMessages(flags: 1)
        XCTAssertEqual(forYou.makeData(), bytes("d4 16 af 87 01 00 00 00"))
        let (_, added, _) = Api.functions.feed.getSponsoredMessages(flags: 0)
        XCTAssertEqual(added.makeData(), bytes("d4 16 af 87 00 00 00 00"))
    }

    func testSponsoredMessagesCarryFirstAfterPosts() throws {
        let raw = bytes("9f ce a4 9a 09 00 00 00 05 00 00 00 03 00 00 00 15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00")
        let (_, _, response) = Api.functions.feed.getSponsoredMessages(flags: 1)
        let result = try XCTUnwrap(response.parse(Buffer(data: raw)))
        guard case let .sponsoredMessages(data) = result else {
            return XCTFail("Expected messages.sponsoredMessages")
        }
        XCTAssertEqual(data.postsBetween, 5)
        XCTAssertEqual(data.firstAfterPosts, 3)
        XCTAssertNil(data.startDelay)
        XCTAssertNil(data.betweenDelay)
        XCTAssertTrue(data.messages.isEmpty)
        XCTAssertTrue(data.chats.isEmpty)
        XCTAssertTrue(data.users.isEmpty)

        let buffer = Buffer()
        result.serialize(buffer, true)
        XCTAssertEqual(buffer.makeData(), raw)
    }
}
