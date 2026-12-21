import XCTest
@testable import TelegramCore

/// A fresh feed asked while News is only loaded, not shown (its requests held by a real `FeedRequestHold`, released as
/// News is first shown): the review of 2026-12-17 found a cancel then answered nothing, leaving the screen's skeleton up,
/// and the held request still replacing the feed later. `starts` counts the requests the ask sends.
final class ForYouReplacementAskTests: XCTestCase {
    private var answers: [String: [ForYouFeedContext.ReplacementResult]] = [:]
    private var starts = 0

    private func completion(_ name: String) -> (ForYouFeedContext.ReplacementResult) -> Void {
        return { [unowned self] result in
            self.answers[name, default: []].append(result)
        }
    }

    private func start() -> () -> Void {
        return { [unowned self] in
            self.starts += 1
        }
    }

    func testACancelWhileHeldAnswersKeptAndSendsNothingAtRelease() {
        let hold = FeedRequestHold(isHeld: true)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        XCTAssertEqual(self.starts, 0)
        let cancelled = ask.cancel()
        XCTAssertEqual(cancelled?.isSent, false)
        cancelled?.completion(.kept)
        XCTAssertEqual(self.answers["first"], [.kept])
        hold.release()
        XCTAssertEqual(self.starts, 0)
        XCTAssertFalse(ask.isWaiting)
        XCTAssertFalse(ask.answer(.replaced))
        XCTAssertEqual(self.answers["first"], [.kept])
    }

    // Asked again before the requests go: one request serves both, the first caller learns `.kept`.
    func testTwoAsksWhileHeldSendOneRequestAtRelease() {
        let hold = FeedRequestHold(isHeld: true)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        ask.ask(self.completion("second"), start: self.start())
        XCTAssertEqual(self.answers["first"], [.kept])
        XCTAssertEqual(self.starts, 0)
        hold.release()
        XCTAssertEqual(self.starts, 1)
        XCTAssertTrue(ask.answer(.replaced))
        XCTAssertEqual(self.answers["first"], [.kept])
        XCTAssertEqual(self.answers["second"], [.replaced])
    }

    // Asked while held and given up after the requests went: its request is out, so the cancel is sent (the context
    // disposes the refresh; reported unsent, its late batch would land under the reader).
    func testACancelAfterTheHeldStartWentIsSent() {
        let hold = FeedRequestHold(isHeld: true)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        hold.release()
        XCTAssertEqual(self.starts, 1)
        let cancelled = ask.cancel()
        XCTAssertEqual(cancelled?.isSent, true)
        cancelled?.completion(.kept)
        XCTAssertEqual(self.answers["first"], [.kept])
        XCTAssertFalse(ask.answer(.replaced))
    }

    // Cancelled, then asked again before the requests go: the start kept for the first ask sends the second's request.
    func testAnAskAfterACancelWhileHeldSendsOneRequestAtRelease() {
        let hold = FeedRequestHold(isHeld: true)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        ask.cancel()?.completion(.kept)
        ask.ask(self.completion("second"), start: self.start())
        hold.release()
        XCTAssertEqual(self.starts, 1)
        XCTAssertTrue(ask.answer(.replaced))
        XCTAssertEqual(self.answers["first"], [.kept])
        XCTAssertEqual(self.answers["second"], [.replaced])
    }

    // Once News was shown, an ask starts its request at once, and a cancel finds it sent (its request is dropped).
    func testAnUnheldAskStartsAtOnceAndItsCancelIsSent() {
        let hold = FeedRequestHold(isHeld: false)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        XCTAssertEqual(self.starts, 1)
        XCTAssertTrue(ask.isWaiting)
        let cancelled = ask.cancel()
        XCTAssertEqual(cancelled?.isSent, true)
        XCTAssertNil(ask.cancel())
        XCTAssertNil(self.answers["first"])
    }

    // Asked again while its request is out: the earlier caller learns `.kept`, the later one takes the answer.
    func testAnUnheldAskAgainLeavesTheEarlierCallerKept() {
        let hold = FeedRequestHold(isHeld: false)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        ask.ask(self.completion("second"), start: self.start())
        XCTAssertEqual(self.answers["first"], [.kept])
        XCTAssertNotNil(ask.take())
        XCTAssertNil(ask.take())
        XCTAssertNil(self.answers["second"])
    }

    func testAnAnswerReachesItsCallerOnce() {
        let hold = FeedRequestHold(isHeld: false)
        let ask = ForYouReplacementAsk(hold: hold)
        ask.ask(self.completion("first"), start: self.start())
        XCTAssertTrue(ask.answer(.replaced))
        XCTAssertFalse(ask.answer(.kept))
        XCTAssertEqual(self.answers["first"], [.replaced])
    }
}
