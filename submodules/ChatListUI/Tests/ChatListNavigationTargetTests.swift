import XCTest
@testable import ChatListUI

/// Where a chat removed from outside the chat lists (a profile's Leave or Delete) is handed for its confirmation and
/// undo, and where that undo shows (#357: Leave Channel did nothing in the info of a channel opened from News).
final class ChatListNavigationTargetTests: XCTestCase {
    private final class Controller {
        let isChatList: Bool

        init(isChatList: Bool = false) {
            self.isChatList = isChatList
        }
    }

    private func source(stack: [Controller], excluding: Controller? = nil, tabs: [Controller], currentTab: Controller?) -> ChatListNavigationTargetSource? {
        return chatListNavigationTargetSource(stack: stack, excluding: excluding, tabs: tabs, currentTab: currentTab, isChatList: { $0.isChatList })
    }

    func testTheSelectedChatListTabIsTheTarget() {
        let calls = Controller(), news = Controller(), chats = Controller(isChatList: true), settings = Controller()
        let tabBar = Controller()
        let info = Controller()
        XCTAssertEqual(self.source(stack: [tabBar, Controller(), info], excluding: info, tabs: [calls, news, chats, settings], currentTab: chats), .tab(index: 2))
    }

    func testAnotherSelectedTabStillFindsTheChatListTab() {
        // A channel opened from News: its info's Leave goes through the Chats tab, though News is the one selected.
        let calls = Controller(), news = Controller(), chats = Controller(isChatList: true), settings = Controller()
        let tabBar = Controller()
        let info = Controller()
        XCTAssertEqual(self.source(stack: [tabBar, Controller(), info], excluding: info, tabs: [calls, news, chats, settings], currentTab: news), .tab(index: 2))
        XCTAssertEqual(self.source(stack: [tabBar, Controller(), info], excluding: info, tabs: [calls, news, chats, settings], currentTab: settings), .tab(index: 2))
    }

    func testAChatListInTheStackComesFirst() {
        // A folder or the Archive pushed over the root is popped back to, whichever tab is selected.
        let news = Controller(), chats = Controller(isChatList: true)
        let tabBar = Controller()
        let archive = Controller(isChatList: true)
        let info = Controller()
        XCTAssertEqual(self.source(stack: [tabBar, archive, Controller(), info], excluding: info, tabs: [news, chats], currentTab: chats), .stack(index: 1))
        XCTAssertEqual(self.source(stack: [tabBar, archive, Controller(), info], excluding: info, tabs: [news, chats], currentTab: news), .stack(index: 1))
    }

    func testTheExcludedControllerIsSkipped() {
        let chats = Controller(isChatList: true)
        let tabBar = Controller()
        let topics = Controller(isChatList: true)
        XCTAssertEqual(self.source(stack: [tabBar, topics], excluding: topics, tabs: [chats], currentTab: chats), .tab(index: 0))
    }

    func testAnExcludedChatListInTheStackFallsBackToTheChatListTab() {
        // A forum's topics opened from News, removed from its own list: the root's chat list takes it.
        let news = Controller(), chats = Controller(isChatList: true)
        let tabBar = Controller()
        let topics = Controller(isChatList: true)
        XCTAssertEqual(self.source(stack: [tabBar, topics], excluding: topics, tabs: [news, chats], currentTab: news), .tab(index: 1))
    }

    func testNoSelectedTabStillFindsTheChatListTab() {
        let news = Controller(), chats = Controller(isChatList: true)
        XCTAssertEqual(self.source(stack: [Controller()], tabs: [news, chats], currentTab: nil), .tab(index: 1))
    }

    func testNoChatListAnywhereHasNoTarget() {
        let news = Controller(), settings = Controller()
        XCTAssertNil(self.source(stack: [Controller(), Controller()], tabs: [news, settings], currentTab: news))
        XCTAssertNil(self.source(stack: [Controller()], tabs: [], currentTab: nil))
    }

    func testTheUndoShowsOnTheChatListWhenItIsOnScreen() {
        let news = Controller(), chats = Controller(isChatList: true)
        XCTAssertTrue(chatListRemovalUndoHost(chatList: chats, tabs: [news, chats], currentTab: chats) === chats)
    }

    func testTheUndoShowsOnTheSelectedTabWhenTheChatListTabIsNot() {
        // Left from News: the undo shows over News, where the stack pops back to.
        let news = Controller(), chats = Controller(isChatList: true)
        XCTAssertTrue(chatListRemovalUndoHost(chatList: chats, tabs: [news, chats], currentTab: news) === news)
    }

    func testAChatListThatIsNoTabKeepsItsUndo() {
        // The Archive or a folder pushed over the root shows its own.
        let news = Controller(), chats = Controller(isChatList: true)
        let archive = Controller(isChatList: true)
        XCTAssertTrue(chatListRemovalUndoHost(chatList: archive, tabs: [news, chats], currentTab: news) === archive)
        XCTAssertTrue(chatListRemovalUndoHost(chatList: archive, tabs: [news, chats], currentTab: nil) === archive)
    }
}
