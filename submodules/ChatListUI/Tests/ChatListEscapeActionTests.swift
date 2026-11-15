import XCTest
@testable import ChatListUI

/// Escape on a hardware keyboard in the chat lists (issue #257): the Archive opened its search instead of being left,
/// and an open chat was not closed. The order: a visible search closes, then an open chat, then a pushed list is left,
/// and only the root list with nothing open opens its search.
final class ChatListEscapeActionTests: XCTestCase {
    private func action(search: Bool = false, covering: ChatListEscapeScreen? = nil, beside: ChatListEscapeScreen? = nil, canLeave: Bool = false) -> ChatListEscapeAction {
        return chatListEscapeAction(ChatListEscapeState(isSearchActive: search, coveringScreen: covering, besideScreen: beside, canLeave: canLeave))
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

    func testAChatPushedOverTheListCloses() {
        XCTAssertEqual(self.action(covering: .chat), .closeChat)
        XCTAssertEqual(self.action(covering: .chat, canLeave: true), .closeChat)
    }

    func testAChatPushedOverAListWithItsSearchOpenClosesFirst() {
        // The search is under the chat, out of sight: the chat goes first, the search with the next Escape.
        XCTAssertEqual(self.action(search: true, covering: .chat), .closeChat)
        XCTAssertEqual(self.action(search: true, covering: .chat, canLeave: true), .closeChat)
    }

    func testAChatBesideTheListCloses() {
        XCTAssertEqual(self.action(beside: .chat), .closeChat)
        XCTAssertEqual(self.action(beside: .chat, canLeave: true), .closeChat)
    }

    func testTheSearchBesideAChatClosesFirst() {
        // In a split view the list's search is in sight next to the chat.
        XCTAssertEqual(self.action(search: true, beside: .chat), .deactivateSearch)
        XCTAssertEqual(self.action(search: true, beside: .chat, canLeave: true), .deactivateSearch)
    }

    func testAListUnderAnotherScreenDoesNothing() {
        // That screen keeps Escape: a list it hides neither opens its search nor goes back.
        XCTAssertEqual(self.action(covering: .other), .none)
        XCTAssertEqual(self.action(covering: .other, canLeave: true), .none)
        XCTAssertEqual(self.action(search: true, covering: .other), .none)
        XCTAssertEqual(self.action(covering: .other, beside: .chat), .none)
    }

    func testAListOverAChatInTheSplitViewClosesTheChatFirst() {
        // A covering screen wins over the one beside; a chat beside wins over leaving.
        XCTAssertEqual(self.action(covering: .chat, beside: .chat), .closeChat)
    }

    func testAnotherScreenBesideTheListKeepsEscape() {
        // A screen in the split view's details column that is not a chat and has no Escape of its own: Escape does
        // not reach past it to leave the list or open its search.
        XCTAssertEqual(self.action(beside: .other), .none)
        XCTAssertEqual(self.action(beside: .other, canLeave: true), .none)
        XCTAssertEqual(self.action(search: true, beside: .other), .deactivateSearch)
    }
}
