import XCTest
@testable import TelegramCore

/// The account machine (`SyncCore/Account/`) through the generated Swift bindings: a launch that reads before it asks,
/// the poll the read makes, content handed to the core coming back as the same objects, handles the core drops
/// released, numbers at the top of the range, the standard-library constants the shaker initializes, and calls from
/// several threads.
final class LeanAccountCoreTests: XCTestCase {
    private final class Token {}

    private final class Recorder {
        var counts: [Int] = []
    }

    private final class WeakBox {
        weak var value: AnyObject?
    }

    private func policy() -> SyncCorePolicy {
        return SyncCorePolicy(gapWaitMillis: 2000, kind: .mainApp)
    }

    private func state(pts: UInt64) -> SyncCoreAccountState {
        return SyncCoreAccountState(pts: pts, qts: 0, date: 100, seq: 1)
    }

    /// Launches `core` and answers its read with `stored`: the poll's getDifference (token 1) is in flight.
    private func poll(_ core: SyncCoreStateRef, stored: SyncCoreAccountState, limit: UInt64? = nil) {
        _ = syncCoreStep(core, .launched)
        _ = syncCoreStep(core, .pollInputs(token: SyncCoreToken(n: 0), inputs: SyncCorePollInputs(stored: stored, ptsTotalLimit: limit)))
    }

    /// A core whose launch's chain ended with an empty difference: idle, its next token 4.
    private func idle(stored: SyncCoreAccountState) -> SyncCoreStateRef {
        let core = syncCoreInitial(policy: self.policy())
        self.poll(core, stored: stored)
        _ = syncCoreStep(core, .answered(token: SyncCoreToken(n: 1), answer: .differenceEmpty(date: 105, seq: 2, content: Token())))
        _ = syncCoreStep(core, .committed(token: SyncCoreToken(n: 2), result: .applied(events: nil, forcesPoll: false)))
        _ = syncCoreStep(core, .chainEnded(token: SyncCoreToken(n: 3), taken: false))
        return core
    }

    func testLaunchReadsThenPolls() {
        let core = syncCoreInitial(policy: self.policy())
        let launched = syncCoreStep(core, .launched)
        guard launched.count == 1, case let .readPollInputs(token) = launched[0] else {
            return XCTFail("expected a read, got \(launched)")
        }
        XCTAssertEqual(token.n, 0)
        let read = syncCoreStep(core, .pollInputs(token: token, inputs: SyncCorePollInputs(stored: self.state(pts: 10), ptsTotalLimit: 10000)))
        guard read.count == 1, case let .send(sendToken, .getDifference(requested, limit)) = read[0] else {
            return XCTFail("expected getDifference, got \(read)")
        }
        XCTAssertEqual(sendToken.n, 1)
        XCTAssertEqual(requested.pts, 10)
        XCTAssertEqual(limit, 10000)
    }

    func testPushedContentComesBackInThePlan() {
        let core = self.idle(stored: self.state(pts: 10))
        let update = Token()
        let peers = Token()
        let source = Token()
        let record = SyncCoreUpdateRecord(span: SyncCoreSpan(last: 11, count: 1), kind: .other, content: update)
        let pushed = syncCoreStep(core, .pushed(groups: [.withPts(updates: [record], peers: peers)], source: source))
        guard pushed.count == 1, case let .startTimer(timer, millis) = pushed[0] else {
            return XCTFail("expected the batch's timer, got \(pushed)")
        }
        XCTAssertEqual(millis, 0)
        let fired = syncCoreStep(core, .timerFired(token: timer))
        guard fired.count == 1, case let .commit(_, plan) = fired[0] else {
            return XCTFail("expected the batch's commit, got \(fired)")
        }
        XCTAssertEqual(plan.origin, .batch)
        XCTAssertEqual(plan.updates.count, 1)
        XCTAssertTrue(plan.updates.first?.content === update)
        XCTAssertTrue(plan.merges.first === peers)
        XCTAssertTrue(plan.sources.first === source)
        XCTAssertEqual(plan.state?.pts, 11)
        if case let .state(guarded) = plan.`guard` {
            XCTAssertEqual(guarded.pts, 10)
        } else {
            XCTFail("expected a state guard, got \(plan.`guard`)")
        }
    }

    /// Review Focus 5: an answer for a token the core does not wait for, and a push a gap wait drops (Q5), release
    /// their handles before the step returns.
    func testDroppedInputReleasesItsHandles() {
        weak var weakAnswer: Token?
        weak var weakSource: Token?
        let core = syncCoreInitial(policy: self.policy())
        self.poll(core, stored: self.state(pts: 10))
        do {
            let content = Token()
            weakAnswer = content
            XCTAssertTrue(syncCoreStep(core, .answered(token: SyncCoreToken(n: 9), answer: .differenceEmpty(date: 1, seq: 1, content: content))).isEmpty)
        }
        XCTAssertNil(weakAnswer)

        let waiting = self.idle(stored: self.state(pts: 10))
        let hole = [
            SyncCoreUpdateRecord(span: SyncCoreSpan(last: 11, count: 1), kind: .other, content: Token()),
            SyncCoreUpdateRecord(span: SyncCoreSpan(last: 13, count: 1), kind: .other, content: Token())
        ]
        guard case let .startTimer(timer, _)? = syncCoreStep(waiting, .pushed(groups: [.withPts(updates: hole, peers: Token())], source: Token())).first else {
            return XCTFail("expected the batch's timer")
        }
        guard case let .commit(commitToken, _)? = syncCoreStep(waiting, .timerFired(token: timer)).first else {
            return XCTFail("expected the batch's commit")
        }
        guard case .startTimer(_, 2000)? = syncCoreStep(waiting, .committed(token: commitToken, result: .applied(events: nil, forcesPoll: false))).first else {
            return XCTFail("expected the gap wait")
        }
        do {
            let source = Token()
            weakSource = source
            XCTAssertTrue(syncCoreStep(waiting, .pushed(groups: [.reset], source: source)).isEmpty)
        }
        XCTAssertNil(weakSource)
    }

    func testAuthKeyDuplicatedEndsTheCycle() {
        let core = syncCoreInitial(policy: self.policy())
        self.poll(core, stored: self.state(pts: 10))
        let failed = syncCoreStep(core, .answered(token: SyncCoreToken(n: 1), answer: .failed(error: .definite(code: 406, description: "AUTH_KEY_DUPLICATED"))))
        guard failed.count == 1, case let .endChain(token, events) = failed[0] else {
            return XCTFail("expected the chain's end, got \(failed)")
        }
        XCTAssertTrue(events.isEmpty)
        let ended = syncCoreStep(core, .chainEnded(token: token, taken: false))
        guard ended.count == 1, case .status(.idle) = ended[0] else {
            return XCTFail("expected idle, got \(ended)")
        }
    }

    func testHandleReleasedOnAnotherThread() {
        let core = syncCoreInitial(policy: self.policy())
        let box = self.stepDroppingAToken(on: DispatchQueue.global(), core: core)
        XCTAssertNil(box.value)
    }

    /// Lean makes and drops the handle on `queue`'s thread, inside the step (an answer for no awaited token). A method of
    /// its own, so that every Swift reference to the token has ended when it returns. A Lean handle made on one thread and
    /// dropped on another is `SyncCore/Host/tests/handle_thread_test.c`.
    private func stepDroppingAToken(on queue: DispatchQueue, core: SyncCoreStateRef) -> WeakBox {
        let box = WeakBox()
        let token = Token()
        box.value = token
        let input = SyncCoreInput.answered(token: SyncCoreToken(n: 99), answer: .differenceEmpty(date: 1, seq: 1, content: token))
        queue.sync {
            XCTAssertTrue(syncCoreStep(core, input).isEmpty)
        }
        return box
    }

    func testNatRoundTripsAtTheTopOfUInt64() {
        let core = syncCoreInitial(policy: self.policy())
        _ = syncCoreStep(core, .launched)
        let top = SyncCoreAccountState(pts: UInt64.max - 1, qts: UInt64.max, date: 1 << 40, seq: UInt64.max)
        let read = syncCoreStep(core, .pollInputs(token: SyncCoreToken(n: 0), inputs: SyncCorePollInputs(stored: top, ptsTotalLimit: UInt64.max)))
        guard case let .send(_, .getDifference(requested, limit))? = read.first else {
            return XCTFail("expected getDifference, got \(read)")
        }
        XCTAssertEqual(requested.pts, UInt64.max - 1)
        XCTAssertEqual(requested.qts, UInt64.max)
        XCTAssertEqual(requested.date, 1 << 40)
        XCTAssertEqual(requested.seq, UInt64.max)
        XCTAssertEqual(limit, UInt64.max)
    }

    func testStdlibConstantsReachableFromTheCoreAreInitialized() {
        XCTAssertEqual(syncCoreDescribe(1234567), "1234567/64")
        XCTAssertEqual(syncCoreDescribeAll([1, 2, 3]), "1,2,3")
    }

    func testInitializationIsIdempotentAcrossThreads() {
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            LeanSyncCore.ensureInitialized()
        }
        let effects = syncCoreStep(syncCoreInitial(policy: self.policy()), .launched)
        guard case .readPollInputs? = effects.first else {
            return XCTFail("expected a read, got \(effects)")
        }
    }

    /// An idle core takes 1000 pushes from a serial queue whose blocks run on several threads: the first starts the
    /// batch's timer, the others join the batch, which commits them all.
    func testStepsOnASerialQueueAcrossThreads() {
        let queue = DispatchQueue(label: "LeanAccountCoreTests.serial")
        let core = self.idle(stored: self.state(pts: 10))
        let recorder = Recorder()
        for k in 0 ..< 1000 {
            queue.async {
                let group = SyncCoreUpdateGroup.updatePts(span: SyncCoreSpan(last: UInt64(11 + k), count: 1), peers: Token())
                recorder.counts.append(syncCoreStep(core, .pushed(groups: [group], source: Token())).count)
            }
        }
        queue.sync {}
        XCTAssertEqual(recorder.counts, [1] + Array(repeating: 0, count: 999))
        guard case let .commit(_, plan)? = syncCoreStep(core, .timerFired(token: SyncCoreToken(n: 4))).first else {
            return XCTFail("expected the batch's commit")
        }
        XCTAssertEqual(plan.state?.pts, 1010)
        XCTAssertEqual(plan.merges.count, 1000)
        XCTAssertEqual(plan.sources.count, 1000)
    }
}
