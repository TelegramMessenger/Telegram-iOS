import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// `getAll()` lists failed messages across every chat (the stale converted media cleanup keeps their files), where
/// `get(peerId:)` reads one chat and stops at 100.
final class MessageHistoryFailedTableTests: XCTestCase {
    private var queue: Queue!
    private var basePath: String!
    private var valueBox: SqliteValueBox!

    override func setUp() {
        super.setUp()
        self.queue = Queue(name: "MessageHistoryFailedTableTests")
        self.basePath = NSTemporaryDirectory() + "MessageHistoryFailedTableTests-" + UUID().uuidString
        self.queue.sync {
            self.valueBox = SqliteValueBox(basePath: self.basePath, queue: self.queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
        }
        XCTAssertNotNil(self.valueBox)
    }

    override func tearDown() {
        self.queue.sync {
            self.valueBox?.internalClose()
            self.valueBox = nil
        }
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func peerId(_ namespace: Int32, _ id: Int64) -> PeerId {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
    }

    func testGetAllListsFailedMessagesOfEveryChat() {
        let user = self.peerId(0, 123456)
        let channel = self.peerId(1, 9876543210)
        var expected = Set<MessageId>()
        for i in 0 ..< 150 {
            expected.insert(MessageId(peerId: user, namespace: 1, id: Int32(i + 1)))
        }
        expected.insert(MessageId(peerId: channel, namespace: 1, id: 7))
        expected.insert(MessageId(peerId: channel, namespace: 3, id: 9))
        let removed = MessageId(peerId: channel, namespace: 1, id: 8)

        var all: [MessageId] = []
        self.queue.sync {
            let table = MessageHistoryFailedTable(valueBox: self.valueBox, table: MessageHistoryFailedTable.tableSpec(15), useCaches: true)
            self.valueBox.begin()
            for id in expected {
                table.add(id)
            }
            table.add(removed)
            table.remove(removed)
            table.beforeCommit()
            self.valueBox.commit()
            all = table.getAll()
        }

        XCTAssertEqual(all.count, expected.count)
        XCTAssertEqual(Set(all), expected)
    }
}
