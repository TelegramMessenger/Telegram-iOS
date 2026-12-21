import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// The notification extension, another process on the same database, is the first to write into a table while the app
/// runs. A connection reads the list of tables when it opens, and a read or a removal in a table it does not know answers
/// nothing, so the app must read the list again once another process has committed (`SqliteValueBox.reloadTables`).
/// Before, a vote in a poll the extension had stored was dropped, the poll not found by its id, and a chat's unread votes
/// counted wrong. Found by the truth server's sessions with the extension on a Postbox of its own (2026-12-16).
final class AnotherProcessTablesTests: StateSyncTestCase {
    private func poll(_ id: Int64) -> TelegramMediaPoll {
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }

    private func message(_ peerId: PeerId, _ id: Int32, media: [Media]) -> StoreMessage {
        return StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: media)
    }

    /// The app has stored messages but no media before, so its connection knows the messages' table and not the media's.
    func testMediaAnotherProcessStoredFirstIsFoundById() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        let poll = self.poll(77)
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([self.message(peerId, 10, media: [])], location: .Random)
        }
        XCTAssertNil(self.fixture.transaction { $0.getMedia(poll.pollId) as? TelegramMediaPoll } ?? nil)

        self.fixture.anotherProcess { transaction in
            let _ = transaction.addMessages([self.message(peerId, 20, media: [poll])], location: .Random)
        }

        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)), "the other process's message is not read")
        XCTAssertNotNil(self.fixture.transaction { $0.getMedia(poll.pollId) as? TelegramMediaPoll } ?? nil, "a poll another process stored is not found by its id")
    }

    /// Deleting the message removes the row of its media, so the same poll stored with another message later belongs to
    /// that one. A removal in a table the app does not know leaves the row pointing at the deleted message.
    func testDeletingAnotherProcessesMessageRemovesItsMediaRow() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        let poll = self.poll(77)
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([self.message(peerId, 10, media: [])], location: .Random)
        }
        self.fixture.anotherProcess { transaction in
            let _ = transaction.addMessages([self.message(peerId, 20, media: [poll])], location: .Random)
        }
        self.fixture.transaction { transaction in
            transaction.deleteMessages([self.messageId(peerId, 20)], forEachMedia: nil)
        }
        self.fixture.transaction { transaction in
            // The app's own first media: from here on its connection knows the table.
            let _ = transaction.addMessages([self.message(peerId, 21, media: [self.poll(78)])], location: .Random)
            let _ = transaction.addMessages([self.message(peerId, 22, media: [poll])], location: .Random)
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getMedia(poll.pollId) as? TelegramMediaPoll } ?? nil, "the poll's row still points at the deleted message")
    }
}
