import Foundation
import XCTest
@testable import Postbox

/// An imported message is still marked as imported after another change writes its row again.
final class ForwardFlagsAfterRewriteTests: XCTestCase {
    private var fixture: MessageHistoryTableFixture!

    override func setUp() {
        super.setUp()
        self.fixture = MessageHistoryTableFixture(name: "ForwardFlagsAfterRewriteTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func imported(_ id: Int32, groupingKey: Int64? = nil, media: [Media] = []) -> StoreMessage {
        let peerId = MessageHistoryTableFixture.peerId(510)
        let forwardInfo = StoreMessageForwardInfo(authorId: peerId, sourceId: nil, sourceMessageId: nil, date: 5, authorSignature: "name", psaType: "psa", flags: [.isImported])
        return StoreMessage(id: MessageHistoryTableFixture.messageId(peer: 510, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: groupingKey, threadId: nil, timestamp: 1000 + id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: peerId, text: "m\(id)", attributes: [], media: media)
    }

    private func check(_ id: Int32, groupingKey: Int64? = nil, file: StaticString = #filePath, line: UInt = #line) {
        self.fixture.transaction { table, _ -> Void in
            guard let index = table.messageHistoryIndexTable.getIndex(MessageHistoryTableFixture.messageId(peer: 510, id: id)), let message = table.getMessage(index) else {
                XCTFail("message \(id) is not stored", file: file, line: line)
                return
            }
            XCTAssertEqual(message.forwardInfo?.flags, [.isImported], file: file, line: line)
            XCTAssertEqual(message.forwardInfo?.authorSignature, "name", file: file, line: line)
            XCTAssertEqual(message.forwardInfo?.psaType, "psa", file: file, line: line)
            XCTAssertEqual(message.authorId, MessageHistoryTableFixture.peerId(510), file: file, line: line)
            XCTAssertEqual(message.text, "m\(id)", file: file, line: line)
            XCTAssertEqual(message.groupingKey, groupingKey, file: file, line: line)
        }
    }

    func testAPictureThatASecondMessageShares() {
        let media = FixtureMedia(id: MediaId(namespace: 1, id: 779), label: "shared")
        let _ = self.fixture.addMessages([self.imported(1, media: [media])])
        self.check(1)
        let _ = self.fixture.addMessages([self.imported(2, media: [media])])
        self.check(1)
        self.check(2)
    }

    func testAnAlbumWithANewGroupingKey() {
        let _ = self.fixture.addMessages([self.imported(1, groupingKey: 3), self.imported(2, groupingKey: 3)])
        self.check(1, groupingKey: 3)
        self.fixture.transaction { table, operations -> Void in
            table.updateMessageGroupingKeysAtomically(ids: [1, 2].map { MessageHistoryTableFixture.messageId(peer: 510, id: $0) }, groupingKey: 4, operationsByPeerId: &operations.operationsByPeerId, updatedMedia: &operations.updatedMedia, unsentMessageOperations: &operations.unsentMessageOperations, updatedPeerReadStateOperations: &operations.updatedPeerReadStateOperations, globalTagsOperations: &operations.globalTagsOperations, pendingActionsOperations: &operations.pendingActionsOperations, updatedMessageActionsSummaries: &operations.updatedMessageActionsSummaries, updatedMessageTagSummaries: &operations.updatedMessageTagSummaries, invalidateMessageTagSummaries: &operations.invalidateMessageTagSummaries)
        }
        self.check(1, groupingKey: 4)
        self.check(2, groupingKey: 4)
    }
}
