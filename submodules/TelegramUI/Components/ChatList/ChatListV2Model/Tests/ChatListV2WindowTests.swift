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

    func test_kinks_insertedAtCrossings() {
        let out = chatListV2InsertingKinkVertices([ChatListV2Vertex(t: 0, offset: 120), ChatListV2Vertex(t: 0.01, offset: 20)], kinks: [54, 0])
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[1].offset, 54)
        XCTAssertEqual(out[1].t, 0.0066, accuracy: 1e-9)
    }

    func test_kinks_bothDirectionsAndNoDuplicates() {
        let out = chatListV2InsertingKinkVertices([
            ChatListV2Vertex(t: 0, offset: 10),
            ChatListV2Vertex(t: 1, offset: -10),
            ChatListV2Vertex(t: 2, offset: 0),
            ChatListV2Vertex(t: 3, offset: 60)
        ], kinks: [54, 0])
        XCTAssertEqual(out.map(\.offset), [10, 0, -10, 0, 54, 60])
        XCTAssertEqual(out.map(\.t), out.map(\.t).sorted())
    }

    func test_kinks_severalBetweenOneVertexPairInOrder() {
        let out = chatListV2InsertingKinkVertices([ChatListV2Vertex(t: 0, offset: 100), ChatListV2Vertex(t: 1, offset: -100)], kinks: [54, 0, -65])
        XCTAssertEqual(out.map(\.offset), [100, 54, 0, -65, -100])
        XCTAssertEqual(out.map(\.t), out.map(\.t).sorted())
    }
}
