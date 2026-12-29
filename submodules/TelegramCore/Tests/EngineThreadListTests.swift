import XCTest
@testable import TelegramCore

final class EngineThreadListTests: XCTestCase {
    func testTopicMutePrecedenceAndExpiry() {
        XCTAssertTrue(threadListMuted(topic: .default, chat: nil, defaultMuted: true, now: 50))
        XCTAssertFalse(threadListMuted(topic: .default, chat: .unmuted, defaultMuted: true, now: 50))
        XCTAssertTrue(threadListMuted(topic: .default, chat: .muted(until: 51), defaultMuted: false, now: 50))
        XCTAssertFalse(threadListMuted(topic: .muted(until: 50), chat: .muted(until: .max), defaultMuted: true, now: 50))
        XCTAssertFalse(threadListMuted(topic: .unmuted, chat: .muted(until: .max), defaultMuted: true, now: 50))
    }

    func testUnarchivePreservesUserDetailsOnly() {
        var status = PeerStatusSettings()
        status.flags = [.canBlock, .autoArchived, .canReport, .canShareContact]
        status.requestChatTitle = "Group"
        let user = unarchivedStatus(status, keepDetails: true)
        XCTAssertEqual(user.flags, [.canShareContact])
        XCTAssertEqual(user.requestChatTitle, "Group")
        let group = unarchivedStatus(status, keepDetails: false)
        XCTAssertEqual(group.flags, [.canShareContact])
        XCTAssertNil(group.requestChatTitle)
    }

    func testCloudReadIdDistinguishesMissingFromZero() {
        XCTAssertNil(EnginePeerReadCounters().maxIncomingReadId)
        XCTAssertEqual(EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 3, count: 1, markedUnread: false).maxIncomingReadId, 0)
        XCTAssertEqual(EnginePeerReadCounters(incomingReadId: 81, outgoingReadId: 99, count: 1, markedUnread: false).maxIncomingReadId, 81)
    }
}
