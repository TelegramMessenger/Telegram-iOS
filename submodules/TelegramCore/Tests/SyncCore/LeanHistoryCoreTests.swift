import XCTest
@testable import TelegramCore

/// The history machine (`SyncCore/History/`) through the generated Swift bindings (M5 Task 5): a view's hole asks
/// `getHistory`'s bounds, its page commits the range the page justifies with the answer's content; a confirming kind
/// reads its candidates and confirms them before the commit; a failure backs off while the next key's hole is filled.
final class LeanHistoryCoreTests: XCTestCase {
    private final class Page {}

    private func entry(peer: UInt64, _ direction: SyncCoreHistoryDirection, reconciles: Bool = false) -> SyncCoreHistoryEntry {
        return SyncCoreHistoryEntry(
            key: SyncCoreHistoryKey(peer: peer, thread: nil, space: 0),
            direction: direction,
            count: 100,
            shape: SyncCoreHistoryShape(aroundInfers: false, sparseAround: false, implicit: false, reconciles: reconciles, validates: false, occupied: false)
        )
    }

    func testViewHoleCommitsWhatItsPageJustifies() {
        let core = syncCoreHistoryInitial()
        let sent = syncCoreHistoryStep(core, .wanted(source: .view, entry: self.entry(peer: 1, .range(start: 10, finish: 20))))
        XCTAssertEqual(sent.count, 1)
        guard case let .send(token, _, bounds) = sent[0] else {
            return XCTFail("expected a send, got \(sent)")
        }
        XCTAssertEqual(token.n, 0)
        // max_id is exclusive: an upward range asks up to its end + 1 (H-e).
        XCTAssertEqual(bounds.maxId, 21)
        XCTAssertEqual(bounds.minId, 9)

        let page = Page()
        let committed = syncCoreHistoryStep(core, .answered(token: SyncCoreToken(n: 0), answer: .page(content: page, ids: [12, 15], total: nil, offsetIdOffset: nil, inexact: false)))
        XCTAssertEqual(committed.count, 1)
        guard case let .commit(commitToken, plan) = committed[0] else {
            return XCTFail("expected a commit, got \(committed)")
        }
        XCTAssertEqual(commitToken.n, 1)
        XCTAssertEqual(plan.closed.lo, 10)
        XCTAssertEqual(plan.closed.hi, 15)
        XCTAssertTrue(plan.content === page)
        XCTAssertEqual(plan.gone, [])

        // The entry pauses 20 s once its fill ended.
        let ended = syncCoreHistoryStep(core, .committed(token: SyncCoreToken(n: 1), result: .applied))
        guard ended.count == 1, case let .startTimer(_, millis) = ended[0] else {
            return XCTFail("expected the pause, got \(ended)")
        }
        XCTAssertEqual(millis, 20000)
    }

    func testConfirmingKindConfirmsItsCandidatesBeforeTheCommit() {
        let core = syncCoreHistoryInitial()
        let _ = syncCoreHistoryStep(core, .wanted(source: .view, entry: self.entry(peer: 1, .around(anchor: 40), reconciles: true)))
        let page = Page()
        let read = syncCoreHistoryStep(core, .answered(token: SyncCoreToken(n: 0), answer: .page(content: page, ids: [35, 45], total: nil, offsetIdOffset: nil, inexact: false)))
        guard read.count == 1, case let .readCandidates(readToken, _, closed, ids, content) = read[0] else {
            return XCTFail("expected the candidates' read, got \(read)")
        }
        XCTAssertEqual(closed.lo, 35)
        XCTAssertEqual(closed.hi, 45)
        XCTAssertEqual(ids, [35, 45])
        XCTAssertTrue(content === page)

        let asked = syncCoreHistoryStep(core, .candidates(token: readToken, ids: [41]))
        guard asked.count == 1, case let .confirm(confirmToken, _, batch, _) = asked[0] else {
            return XCTFail("expected a confirmation, got \(asked)")
        }
        XCTAssertEqual(batch, [41])

        let committed = syncCoreHistoryStep(core, .confirmed(token: confirmToken, gone: [41]))
        guard committed.count == 1, case let .commit(_, plan) = committed[0] else {
            return XCTFail("expected a commit, got \(committed)")
        }
        XCTAssertEqual(plan.gone, [41])
        XCTAssertEqual(plan.closed.lo, 35)
        XCTAssertEqual(plan.closed.hi, 45)
    }

    func testFailureBacksOffAndTheNextKeyIsFilled() {
        let core = syncCoreHistoryInitial()
        let _ = syncCoreHistoryStep(core, .wanted(source: .view, entry: self.entry(peer: 1, .range(start: 10, finish: 20))))
        let _ = syncCoreHistoryStep(core, .wanted(source: .view, entry: self.entry(peer: 1, .range(start: 30, finish: 40))))
        let failed = syncCoreHistoryStep(core, .answered(token: SyncCoreToken(n: 0), answer: .failed(error: .transient)))
        XCTAssertEqual(failed.count, 2)
        guard case let .startTimer(_, millis) = failed[0] else {
            return XCTFail("expected the backoff first, got \(failed)")
        }
        XCTAssertEqual(millis, 200)
        guard case let .send(_, next, _) = failed[1], case let .range(start, _) = next.direction else {
            return XCTFail("expected the key's next hole, got \(failed)")
        }
        XCTAssertEqual(start, 30)
    }
}
