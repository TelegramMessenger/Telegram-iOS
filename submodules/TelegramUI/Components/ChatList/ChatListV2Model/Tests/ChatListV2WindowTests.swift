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
    }
}
