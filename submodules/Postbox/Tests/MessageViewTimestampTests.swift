import XCTest
@testable import Postbox

final class MessageViewTimestampTests: XCTestCase {
    private let first = MessageHistoryTableFixture.messageId(peer: 600, id: 1)
    private let second = MessageHistoryTableFixture.messageId(peer: 600, id: 2)

    private func makeFixture() -> PostboxFixture {
        let fixture = PostboxFixture(name: "MessageViewTimestampTests")
        fixture.transaction { transaction in
            let _ = transaction.addMessages([
                MessageHistoryTableFixture.storeMessage(id: self.first, timestamp: 100, flags: [.Unsent]),
                MessageHistoryTableFixture.storeMessage(id: self.second, timestamp: 101, flags: [.Unsent])
            ], location: .Random)
        }
        return fixture
    }

    func testPendingMessageMovesInBothViewsAndCanStillBeRemoved() {
        let fixture = self.makeFixture()
        defer { fixture.close() }
        let single = fixture.observeMessage(self.second)
        let multiple = fixture.observe(.messages([self.first, self.second]), as: MessagesView.self)
        let unchanged = fixture.observeMessage(self.first)
        XCTAssertEqual(single.waitForValues(count: 1).last?.message?.timestamp, 101)
        XCTAssertEqual(multiple.waitForValues(count: 1).last?.messages[self.second]?.timestamp, 101)
        unchanged.waitForValues(count: 1)

        fixture.transaction { transaction in
            transaction.offsetPendingMessagesTimestamps(lowerBound: self.first, excludeIds: [], timestamp: 200)
        }
        let stored = fixture.transaction { $0.getMessage(self.second) } ?? nil
        XCTAssertEqual(stored?.timestamp, 200)
        XCTAssertEqual(single.values.last?.message?.timestamp, 200)
        XCTAssertEqual(single.values.last?.message?.stableVersion, stored?.stableVersion)
        XCTAssertEqual(multiple.values.last?.messages[self.second]?.timestamp, 200)
        XCTAssertEqual(multiple.values.last?.messages[self.first]?.timestamp, 100)
        XCTAssertEqual(unchanged.values.count, 1)

        fixture.transaction { transaction in
            transaction.deleteMessages([self.second], forEachMedia: nil)
        }
        XCTAssertNil(fixture.transaction { $0.getMessage(self.second) } ?? nil)
        XCTAssertNil(single.values.last?.message)
        XCTAssertNil(multiple.values.last?.messages[self.second])
    }

    func testRemovalInTheSameTransactionAsTheMove() {
        let fixture = self.makeFixture()
        defer { fixture.close() }
        let single = fixture.observeMessage(self.second)
        XCTAssertEqual(single.waitForValues(count: 1).last?.message?.timestamp, 101)
        fixture.transaction { transaction in
            transaction.offsetPendingMessagesTimestamps(lowerBound: self.first, excludeIds: [], timestamp: 200)
            transaction.deleteMessages([self.second], forEachMedia: nil)
        }
        XCTAssertNil(fixture.transaction { $0.getMessage(self.second) } ?? nil)
        XCTAssertNil(single.values.last?.message)
    }
}
