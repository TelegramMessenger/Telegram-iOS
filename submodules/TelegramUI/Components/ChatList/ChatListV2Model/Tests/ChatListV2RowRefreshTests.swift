import XCTest
import ChatListV2Model

/// `ChatListNode`'s `forceAllUpdated` (CLN:2862-2869): the rows are built from more than their entries (the folders, which
/// draw the folder tags, and Premium), so a change of those lays every row out again, entries unchanged.
final class ChatListV2RowRefreshTests: XCTestCase {
    func test_theFirstInputs_startAtZero() {
        let refresh = ChatListV2RowRefresh<String>()
        XCTAssertEqual(refresh.revision(for: "a"), 0)
    }

    func test_unchangedInputs_keepTheRevision() {
        let refresh = ChatListV2RowRefresh<String>()
        _ = refresh.revision(for: "a")
        XCTAssertEqual(refresh.revision(for: "a"), 0)
    }

    func test_changedInputs_bumpTheRevision() {
        let refresh = ChatListV2RowRefresh<String>()
        _ = refresh.revision(for: "a")
        XCTAssertEqual(refresh.revision(for: "b"), 1)
        XCTAssertEqual(refresh.revision(for: "b"), 1)
    }

    /// Going back to earlier inputs is a change too: the rows show the latest ones.
    func test_returningToEarlierInputs_bumpsAgain() {
        let refresh = ChatListV2RowRefresh<String>()
        _ = refresh.revision(for: "a")
        _ = refresh.revision(for: "b")
        XCTAssertEqual(refresh.revision(for: "a"), 2)
    }
}
