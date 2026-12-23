import XCTest
import ChatListV2Model

/// A page's window requests (`ChatListV2PageData`): the promise they go through drops a request equal to the last, so
/// such a request must not start a wait no view would end; and only the last request's view ends the wait.
final class ChatListV2RequestTrackerTests: XCTestCase {
    func test_aNewRequestWaitsForItsView() {
        var tracker = ChatListV2RequestTracker(initial: 1)
        XCTAssertTrue(tracker.make(2))
        XCTAssertTrue(tracker.isPending)
        tracker.received(2)
        XCTAssertFalse(tracker.isPending)
    }

    func test_theLastRequestAgain_isNotMade_andWaitsForNothing() {
        var tracker = ChatListV2RequestTracker(initial: 1)
        XCTAssertFalse(tracker.make(1))
        XCTAssertFalse(tracker.isPending)
    }

    func test_aViewOfAnEarlierRequest_doesNotEndTheWait() {
        var tracker = ChatListV2RequestTracker(initial: 1)
        XCTAssertTrue(tracker.make(2))
        tracker.received(1)
        XCTAssertTrue(tracker.isPending)
    }

    func test_theSameRequestWhileWaiting_keepsWaitingForItsView() {
        var tracker = ChatListV2RequestTracker(initial: 1)
        XCTAssertTrue(tracker.make(2))
        XCTAssertFalse(tracker.make(2))
        XCTAssertTrue(tracker.isPending)
        tracker.received(2)
        XCTAssertFalse(tracker.isPending)
    }
}

/// The deferred folder state after a removed selected folder (`ChatListV2Screen.reloadFolders`): each emission takes a
/// token at its start; its state applies only while no later emission has taken one.
final class ChatListV2LatestTokenTests: XCTestCase {
    /// The switch can finish (and apply) inside the emission that took the token.
    func test_aTokenIsLatestRightAfterItIsTaken() {
        var tokens = ChatListV2LatestToken()
        let token = tokens.take()
        XCTAssertTrue(tokens.isLatest(token))
    }

    func test_aLaterTokenSupersedesAnEarlierOne() {
        var tokens = ChatListV2LatestToken()
        let first = tokens.take()
        let second = tokens.take()
        XCTAssertFalse(tokens.isLatest(first))
        XCTAssertTrue(tokens.isLatest(second))
    }
}
