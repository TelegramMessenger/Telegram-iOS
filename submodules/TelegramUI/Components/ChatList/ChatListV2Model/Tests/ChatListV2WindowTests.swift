import XCTest
import ChatListV2Model

final class ChatListV2WindowTests: XCTestCase {
    func test_window_nothingInTheMiddle() {
        XCTAssertNil(chatListV2WindowRequest(count: 160, hasLater: true, hasEarlier: true, loadedRange: 60...80, plannedRestIndex: nil))
    }

    func test_window_nearTopWithLater() {
        XCTAssertEqual(chatListV2WindowRequest(count: 160, hasLater: true, hasEarlier: false, loadedRange: 15...30, plannedRestIndex: nil), .around(displayIndex: 15))
    }

    func test_window_nearTopWithoutLaterIsFinal() {
        XCTAssertNil(chatListV2WindowRequest(count: 160, hasLater: false, hasEarlier: false, loadedRange: 0...12, plannedRestIndex: nil))
    }

    func test_window_nearBottomWithEarlier() {
        XCTAssertEqual(chatListV2WindowRequest(count: 50, hasLater: false, hasEarlier: true, loadedRange: 20...40, plannedRestIndex: nil), .around(displayIndex: 40))
    }

    func test_window_topWinsWhenBothApply() {
        XCTAssertEqual(chatListV2WindowRequest(count: 30, hasLater: true, hasEarlier: true, loadedRange: 5...25, plannedRestIndex: nil), .around(displayIndex: 5))
    }

    func test_window_requestsAtLaunchWhenPlannedRestIsPastTheEnd() {
        XCTAssertEqual(chatListV2WindowRequest(count: 160, hasLater: false, hasEarlier: true, loadedRange: 60...75, plannedRestIndex: 190), .around(displayIndex: 75))
        XCTAssertEqual(chatListV2WindowRequest(count: 160, hasLater: true, hasEarlier: false, loadedRange: 60...75, plannedRestIndex: -40), .around(displayIndex: 60))
    }

    func test_window_plannedRestPastAnEndWinsOverTheTopTiebreak() {
        // Near the top of an array with newer rows above, but a flight is heading past its bottom.
        XCTAssertEqual(chatListV2WindowRequest(count: 160, hasLater: true, hasEarlier: true, loadedRange: 10...25, plannedRestIndex: 200), .around(displayIndex: 25))
    }

    func test_window_values() {
        XCTAssertEqual(ChatListV2Window.initialCount, 50)
        XCTAssertEqual(ChatListV2Window.navigationCount, 160)
        XCTAssertEqual(ChatListV2Window.edgeThreshold, 20)
        XCTAssertEqual(ChatListV2Window.hiddenRowsGrowth, 100)
    }

    func test_hiddenRows_growsTheTopWindowWhenFewRowsShow() {
        // 50 read, 6 shown: the moved window's rule would centre on a shown row and may show nothing new.
        XCTAssertEqual(chatListV2HiddenRowsWindowRequest(topWindowCount: 50, readCount: 50, count: 6, hasEarlier: true, loadedRange: 0...5, plannedRestIndex: nil), .top(count: 150))
    }

    func test_hiddenRows_growsAgainWhenTheGrowthShowedNothingNew() {
        XCTAssertEqual(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 150, count: 6, hasEarlier: true, loadedRange: 0...5, plannedRestIndex: nil), .top(count: 250))
    }

    func test_hiddenRows_nothingAwayFromTheEnd() {
        XCTAssertNil(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 150, count: 120, hasEarlier: true, loadedRange: 10...40, plannedRestIndex: nil))
    }

    func test_hiddenRows_growsAtLaunchWhenPlannedRestIsNearTheEnd() {
        XCTAssertEqual(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 150, count: 120, hasEarlier: true, loadedRange: 10...40, plannedRestIndex: 110), .top(count: 250))
    }

    func test_hiddenRows_nothingAtTheListsEnd() {
        XCTAssertNil(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 150, count: 6, hasEarlier: false, loadedRange: 0...5, plannedRestIndex: nil))
        // Postbox returned well short of the rows asked for: nothing more to read.
        XCTAssertNil(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 120, count: 6, hasEarlier: true, loadedRange: 0...5, plannedRestIndex: nil))
    }

    func test_hiddenRows_growsWhenEveryChatReadIsHidden() {
        XCTAssertEqual(chatListV2HiddenRowsWindowRequest(topWindowCount: 50, readCount: 50, count: 0, hasEarlier: true, loadedRange: nil, plannedRestIndex: nil), .top(count: 150))
    }

    func test_hiddenRows_waitsForRowsShownButNotLoaded() {
        XCTAssertNil(chatListV2HiddenRowsWindowRequest(topWindowCount: 50, readCount: 50, count: 30, hasEarlier: true, loadedRange: nil, plannedRestIndex: nil))
    }

    func test_hiddenRows_toleratesASlightlyShortRead() {
        XCTAssertEqual(chatListV2HiddenRowsWindowRequest(topWindowCount: 150, readCount: 140, count: 6, hasEarlier: true, loadedRange: 0...5, plannedRestIndex: nil), .top(count: 250))
    }
}
