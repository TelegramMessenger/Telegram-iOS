import Foundation
import XCTest
@testable import Postbox

/// The view of counter stats: one value at subscription, then one per transaction that changed a watched key.
final class MessageCounterStatsViewTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let key = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(1), threadId: nil, kind: .mention)
    private let otherKey = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(2), threadId: nil, kind: .mention)

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageCounterStatsViewTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func reset(_ key: MessageCounterKey, count: Int32) {
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: count, confirmed: true, answerMessageIds: [])
        }
    }

    func testStatsViewSeesEachChange() {
        let key = self.key
        let recorder = self.fixture.observe(.messageCounterStats(keys: [key]), as: MessageCounterStatsView.self)
        XCTAssertEqual(recorder.waitForValues(count: 1).last?.stats, [:])
        self.reset(key, count: 3)
        XCTAssertEqual(recorder.waitForValues(count: 2).last?.stats[key]?.count, 3)
        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(key, id: 120, isMember: true)
        }
        XCTAssertEqual(recorder.waitForValues(count: 3).last?.stats[key]?.count, 4)
    }

    func testStatsViewIgnoresOtherKeys() {
        let recorder = self.fixture.observe(.messageCounterStats(keys: [self.key]), as: MessageCounterStatsView.self)
        recorder.waitForValues(count: 1)
        self.reset(self.otherKey, count: 5)
        self.reset(self.key, count: 2)
        let values = recorder.waitForValues(count: 2)
        XCTAssertEqual(values.count, 2, "only the watched key's change produced a value")
        XCTAssertEqual(values.last?.stats[self.key]?.count, 2)
        XCTAssertNil(values.last?.stats[self.otherKey])
    }
}
