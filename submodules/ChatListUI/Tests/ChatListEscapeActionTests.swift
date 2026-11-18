import XCTest
@testable import ChatListUI

/// Escape on a hardware keyboard in the chat lists: it closes the screen on top. A screen presented over everything
/// keeps it, then a screen over the list closes, then a visible search, then the screen beside the list; a pushed list
/// is left, and only the root list with nothing open opens its search.
final class ChatListEscapeActionTests: XCTestCase {
    private func action(presented: Bool = false, search: Bool = false, covering: Bool = false, beside: Bool = false, canLeave: Bool = false) -> ChatListEscapeAction {
        return chatListEscapeAction(ChatListEscapeState(isUnderPresentedScreen: presented, isSearchActive: search, hasCoveringScreen: covering, hasBesideScreen: beside, canLeave: canLeave))
    }

    func testTheRootListOpensItsSearch() {
        XCTAssertEqual(self.action(), .activateSearch)
    }

    func testAnOpenSearchCloses() {
        XCTAssertEqual(self.action(search: true), .deactivateSearch)
        XCTAssertEqual(self.action(search: true, canLeave: true), .deactivateSearch)
    }

    func testAPushedListIsLeft() {
        // The Archive, a forum's topics, Saved Messages' chats.
        XCTAssertEqual(self.action(canLeave: true), .leave)
    }

    func testAScreenPushedOverTheListCloses() {
        // A chat, or any other screen that registered no Escape of its own.
        XCTAssertEqual(self.action(covering: true), .closeScreen)
        XCTAssertEqual(self.action(covering: true, canLeave: true), .closeScreen)
    }

    func testAScreenPushedOverAListWithItsSearchOpenClosesFirst() {
        // The search is under the screen, out of sight: the screen goes first, the search with the next Escape.
        XCTAssertEqual(self.action(search: true, covering: true), .closeScreen)
        XCTAssertEqual(self.action(search: true, covering: true, canLeave: true), .closeScreen)
    }

    func testAScreenBesideTheListCloses() {
        XCTAssertEqual(self.action(beside: true), .closeScreen)
        XCTAssertEqual(self.action(beside: true, canLeave: true), .closeScreen)
    }

    func testTheSearchBesideAScreenClosesFirst() {
        // In a split view the list's search is in sight next to the screen.
        XCTAssertEqual(self.action(search: true, beside: true), .deactivateSearch)
        XCTAssertEqual(self.action(search: true, beside: true, canLeave: true), .deactivateSearch)
    }

    func testAScreenOverTheListInTheSplitViewClosesBeforeTheOneBeside() {
        XCTAssertEqual(self.action(covering: true, beside: true), .closeScreen)
    }

    func testNothingUnderAPresentedScreenCloses() {
        // The media viewer, a story, a sheet: the top screen, which took Escape itself or ignores it. The chat or list
        // under it neither closes nor opens its search.
        XCTAssertEqual(self.action(presented: true), .none)
        XCTAssertEqual(self.action(presented: true, canLeave: true), .none)
        XCTAssertEqual(self.action(presented: true, search: true), .none)
        XCTAssertEqual(self.action(presented: true, covering: true), .none)
        XCTAssertEqual(self.action(presented: true, beside: true), .none)
    }
}
