import Foundation
import XCTest
@testable import Postbox

final class MessageHistoryTagsSummaryTests: XCTestCase {
    func testClearingInvalidatedTagsKeepsThePreviousThreadPending() {
        let fixture = PostboxFixture(name: "InvalidatedTagSummaryTests")
        defer { fixture.close() }
        let peerId = MessageHistoryTableFixture.peerId(713)
        let tag = MemoryBuffer(data: Data([1, 2, 3, 4, 5, 6, 7]))
        fixture.transaction { transaction in
            for threadId: Int64 in [255, 256] {
                transaction.invalidateMessageHistoryTagsSummary(peerId: peerId, threadId: threadId, namespace: 0, tagMask: [], customTag: tag)
            }
            transaction.invalidateMessageHistoryTagsSummary(peerId: peerId, threadId: 256, namespace: 0, tagMask: [], customTag: nil)
        }

        func pending(_ threadId: Int64) -> Set<InvalidatedMessageHistoryTagsSummaryEntry> {
            let key = PostboxViewKey.invalidatedMessageHistoryTagSummaries(peerId: peerId, threadId: threadId, tagMask: [], namespace: 0)
            let view = fixture.observe(key, as: InvalidatedMessageHistoryTagSummariesView.self)
            view.waitForValues(count: 1)
            return view.values.last?.entries ?? []
        }
        let entries = pending(256)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.key.threadId == 256 })
        fixture.transaction { transaction in
            transaction.removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: peerId, threadId: 256, namespace: 0, tagMask: [])
        }
        fixture.reopen()
        XCTAssertTrue(pending(256).isEmpty)
        XCTAssertEqual(pending(255).first?.key.customTag, tag)
    }

    func testCustomTagsStayInTheRequestedThreadAcrossCommits() {
        let fixture = PostboxFixture(name: "MessageHistoryTagsSummaryTests")
        defer { fixture.close() }
        let peerId = MessageHistoryTableFixture.peerId(713)
        let first = MemoryBuffer(data: Data([1, 2, 3, 4, 5, 6, 7]))
        let second = MemoryBuffer(data: Data([1, 2, 3, 4, 5, 6, 8]))

        func checkThreads(_ transaction: Transaction) {
            func tags(_ threadId: Int64) -> [MemoryBuffer] {
                return transaction.getMessageTagSummaryCustomTags(peerId: peerId, threadId: threadId, tagMask: [], namespace: 0)
            }
            XCTAssertEqual(tags(255), [first])
            XCTAssertEqual(tags(256), [second])
            XCTAssertTrue(tags(257).isEmpty)
        }

        fixture.transaction { transaction in
            transaction.replaceMessageTagSummary(peerId: peerId, threadId: 255, tagMask: [], namespace: 0, customTag: first, count: 1, maxId: 10)
            transaction.replaceMessageTagSummary(peerId: peerId, threadId: 256, tagMask: [], namespace: 0, customTag: second, count: 1, maxId: 10)
            checkThreads(transaction)
        }
        fixture.transaction { transaction in
            checkThreads(transaction)
        }
        fixture.reopen()
        fixture.transaction { transaction in
            checkThreads(transaction)
        }
    }
}
