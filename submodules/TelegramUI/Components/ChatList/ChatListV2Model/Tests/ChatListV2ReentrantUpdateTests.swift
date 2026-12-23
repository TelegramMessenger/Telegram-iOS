import XCTest
import ChatListV2Model

/// The crash of 2026-11 (a user's log): pulling the hidden archive out during a page's pass changed the page's state, the
/// header model followed it synchronously and asked the screen to update while the screen was updating
/// (`ComponentHostView`: `precondition(!isUpdating)`). Such a request now waits for the next main-queue turn, and the
/// hidden row counts as on screen while collapsed, as the old list counted it, so the nested pass no longer undoes the
/// reveal.
final class ChatListV2ReentrantUpdateTests: XCTestCase {
    private enum Transition: Equatable {
        case immediate
        case animated(Int)
    }

    private func isImmediate(_ transition: Transition) -> Bool {
        return transition == .immediate
    }

    // MARK: - The deferred update

    func test_theFirstRequestIsKeptAndScheduledOnce() {
        var deferred = ChatListV2DeferredUpdate<Transition>()
        XCTAssertTrue(deferred.keep(.immediate, isImmediate: self.isImmediate), "the first schedules the flush")
        XCTAssertFalse(deferred.keep(.immediate, isImmediate: self.isImmediate), "later ones join it")
        XCTAssertEqual(deferred.take(), .immediate)
        XCTAssertNil(deferred.take(), "taken once")
        XCTAssertTrue(deferred.keep(.animated(1), isImmediate: self.isImmediate), "after the flush the next one schedules again")
    }

    func test_anImmediateRequestNeverReplacesAnAnimatedOne() {
        var deferred = ChatListV2DeferredUpdate<Transition>()
        _ = deferred.keep(.animated(1), isImmediate: self.isImmediate)
        _ = deferred.keep(.immediate, isImmediate: self.isImmediate)
        XCTAssertEqual(deferred.take(), .animated(1))
    }

    func test_theLatestAnimatedRequestWins() {
        var deferred = ChatListV2DeferredUpdate<Transition>()
        _ = deferred.keep(.immediate, isImmediate: self.isImmediate)
        _ = deferred.keep(.animated(1), isImmediate: self.isImmediate)
        _ = deferred.keep(.animated(2), isImmediate: self.isImmediate)
        XCTAssertEqual(deferred.take(), .animated(2))
    }

    // MARK: - The hidden row on screen

    func test_aCollapsedHiddenRowJustAboveTheFirstVisibleCounts() {
        // The archive hidden by default sits at 0 with no height until it is revealed: the first visible row is 1.
        XCTAssertTrue(chatListV2CountsHiddenRow(index: 0, firstVisible: 1, lastVisible: 9))
    }

    func test_aHiddenRowFurtherAboveDoesNotCount() {
        XCTAssertFalse(chatListV2CountsHiddenRow(index: 0, firstVisible: 2, lastVisible: 9))
    }

    func test_aHiddenRowInsideTheVisibleRangeCounts() {
        XCTAssertTrue(chatListV2CountsHiddenRow(index: 4, firstVisible: 1, lastVisible: 9))
        XCTAssertTrue(chatListV2CountsHiddenRow(index: 9, firstVisible: 1, lastVisible: 9))
        XCTAssertFalse(chatListV2CountsHiddenRow(index: 10, firstVisible: 1, lastVisible: 9))
    }
}
