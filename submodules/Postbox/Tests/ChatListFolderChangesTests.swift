import Foundation
import XCTest
@testable import Postbox

/// The in-memory marks of chat-list folder changes (`ChatListFolderChanges`, read through
/// `Transaction.chatListFolderChangeMark` and `chatListFolderChanged(_:since:)`): a chat-list page reads the mark
/// when its request goes out and writes no folder for a chat whose folder changed after it.
final class ChatListFolderChangesTests: XCTestCase {
    private let peerA = MessageHistoryTableFixture.peerId(900)
    private let peerB = MessageHistoryTableFixture.peerId(901)

    func testAChangeAfterTheMarkIsSeenAndOneBeforeItIsNot() {
        let changes = ChatListFolderChanges()
        changes.note(self.peerA)
        let mark = changes.mark
        XCTAssertFalse(changes.changed(self.peerA, since: mark), "a change before the mark counted as after it")
        XCTAssertFalse(changes.changed(self.peerB, since: mark), "a chat never changed counted as changed")
        changes.note(self.peerB)
        XCTAssertTrue(changes.changed(self.peerB, since: mark))
        XCTAssertFalse(changes.changed(self.peerA, since: mark))
        changes.note(self.peerA)
        XCTAssertTrue(changes.changed(self.peerA, since: mark), "a second change after the mark was not seen")
    }

    func testTheMarkOfAFreshRecordIsZeroAndNothingChanged() {
        let changes = ChatListFolderChanges()
        XCTAssertEqual(changes.mark, 0)
        XCTAssertFalse(changes.changed(self.peerA, since: 0))
    }
}
