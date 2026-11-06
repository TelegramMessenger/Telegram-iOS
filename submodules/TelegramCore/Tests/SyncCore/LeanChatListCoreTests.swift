import XCTest
@testable import TelegramCore

/// The chat-list machine (`SyncCore/ChatList/`) through the generated Swift bindings (M4 Task 5): a wanted hole asks
/// for its page, the answer commits guarded by its hole carrying the answer's content, and a failure backs off while
/// the next hole is filled.
final class LeanChatListCoreTests: XCTestCase {
    private final class Page {}

    private func hole(_ date: UInt64, folder: UInt64 = 0) -> SyncCoreChatListHole {
        return SyncCoreChatListHole(folder: folder, index: SyncCoreChatListHoleIndex(timestamp: date, messageId: date, peer: 1))
    }

    private func isSend(_ effect: SyncCoreChatListEffect, token: UInt64, date: UInt64) -> Bool {
        if case let .send(t, h) = effect {
            return t.n == token && h.index.timestamp == date
        }
        return false
    }

    func testWantedHoleCommitsItsPageGuardedByIt() {
        let core = syncCoreChatListInitial()
        let sent = syncCoreChatListStep(core, .wanted(hole: self.hole(2000)))
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(self.isSend(sent[0], token: 0, date: 2000))

        let page = Page()
        let committed = syncCoreChatListStep(core, .answered(token: SyncCoreToken(n: 0), answer: .page(content: page)))
        XCTAssertEqual(committed.count, 1)
        guard case let .commit(token, plan) = committed[0] else {
            return XCTFail("expected a commit, got \(committed)")
        }
        XCTAssertEqual(token.n, 1)
        XCTAssertEqual(plan.hole.index.timestamp, 2000)
        XCTAssertTrue(plan.content === page)

        XCTAssertEqual(syncCoreChatListStep(core, .committed(token: SyncCoreToken(n: 1), result: .applied)).count, 0)
    }

    func testFailureBacksOffAndTheNextHoleIsFilled() {
        let core = syncCoreChatListInitial()
        let _ = syncCoreChatListStep(core, .wanted(hole: self.hole(2000)))
        let _ = syncCoreChatListStep(core, .wanted(hole: self.hole(1000, folder: 1)))
        let failed = syncCoreChatListStep(core, .answered(token: SyncCoreToken(n: 0), answer: .failed(error: .transient)))
        XCTAssertEqual(failed.count, 2)
        guard case let .startTimer(_, millis) = failed[0] else {
            return XCTFail("expected the backoff first, got \(failed)")
        }
        XCTAssertEqual(millis, 200)
        XCTAssertTrue(self.isSend(failed[1], token: 2, date: 1000))
    }
}
