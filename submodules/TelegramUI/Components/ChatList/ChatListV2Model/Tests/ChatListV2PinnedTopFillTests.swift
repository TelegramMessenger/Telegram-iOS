import XCTest
import ChatListV2Model

/// The pinned colour above the first row (`ChatListNode`'s `keepTopItemOverscrollBackground`, CLN:3618-3657): any of the
/// first three rows pinned, every row taking a slot; never in the side list.
final class ChatListV2PinnedTopFillTests: XCTestCase {
    func test_aPinnedChatFirst_shows() {
        XCTAssertTrue(chatListV2ShowsPinnedTopFill(topRows: [.chat(isPinned: true), .chat(isPinned: false)], isSideList: false))
    }

    func test_aPinnedChatThird_shows() {
        XCTAssertTrue(chatListV2ShowsPinnedTopFill(topRows: [.other, .chat(isPinned: false), .chat(isPinned: true)], isSideList: false))
    }

    /// Rows that are not chats take a slot too: a pinned chat fourth is past the three.
    func test_aPinnedChatFourth_doesNotShow() {
        XCTAssertFalse(chatListV2ShowsPinnedTopFill(topRows: [.other, .sideListAllMessages, .chat(isPinned: false), .chat(isPinned: true)], isSideList: false))
    }

    func test_noPinnedChats_doesNotShow() {
        XCTAssertFalse(chatListV2ShowsPinnedTopFill(topRows: [.chat(isPinned: false), .chat(isPinned: false)], isSideList: false))
    }

    func test_theArchive_showsWhenPinnedAndNotHidden() {
        XCTAssertTrue(chatListV2ShowsPinnedTopFill(topRows: [.archive(isPinned: true, hiddenByDefault: false)], isSideList: false))
        XCTAssertFalse(chatListV2ShowsPinnedTopFill(topRows: [.archive(isPinned: true, hiddenByDefault: true)], isSideList: false))
    }

    func test_theSideList_neverShows() {
        XCTAssertFalse(chatListV2ShowsPinnedTopFill(topRows: [.chat(isPinned: true)], isSideList: true))
    }

    func test_noRows_doesNotShow() {
        XCTAssertFalse(chatListV2ShowsPinnedTopFill(topRows: [], isSideList: false))
    }
}
