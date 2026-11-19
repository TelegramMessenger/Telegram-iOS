# Task RB: consecutive resets back off; dialogsNotModified is retried

## Goal

A differenceTooLong reset that is not the first in a row in its poll cycle waits first: 1 s, doubling up to 60 s,
and the count starts over after a poll that needed no reset. A reset that gets `messages.dialogsNotModified` writes
nothing, so the cycle's follow-up getDifference meets differenceTooLong again and the reset is retried on that
backoff until a chat list arrives (spec section 3 points 5 and 6). Nothing gives up (owner rule 1).

## Today (after RS)

- Every `differenceTooLong` answer resets at once and polls again (RS). A server that keeps answering
  differenceTooLong, or a reset that keeps getting `dialogsNotModified` (pts stays old, so the next poll asks
  from the same pts), turns the cycle into a hot loop.
- `AccountStateManager.swift:134` (HEAD) holds the only other test-scaled static, `gapWaitTimeout`.
- `ResetState.swift` (post-RS) still describes `dialogsNotModified` as "goes on from the old pts" with no word about
  the retry (HEAD `:14-17` is the Q11 comment and log line).
- The Q11 test (after RS) ends the cycle with one reset because its follow-up is scripted as final.

## Design

- `AccountStateManager.consecutiveResetDelay: (Int) -> Double` (fixed interface; internal static, after
  `gapWaitTimeout`): `n <= 1` -> 0, else `min(60, 2^(n-2))`, computed with a clamped shift so a large `n` cannot
  overflow.
- `Impl.consecutiveResetCount`: `+= 1` in `handleResult`'s reset branch, `= 0` at the top of its other branch (any
  poll that needed no reset: a final difference, a slice, the AUTH_KEY_DUPLICATED skip, the state-mismatch restart).
  Both run on the manager queue.
- The wait is `_internal_resetAccountState(...) |> delay(resetDelay, queue: strongSelf.queue)`, built only when the
  delay is above 0, so a first reset has no extra hop. The running poll stays at the head of the queue and
  isUpdating stays true meanwhile. Rejected: `operationTimer` (shared with `collectUpdateGroups` and invalidated
  at every poll start); rejected: a retry loop for `dialogsNotModified` inside `ResetState.swift` (it would
  re-fetch the chat list without asking whether the gap is still too long, and would need its own backoff state).
- `dialogsNotModified` needs no code change beyond the comment and log line: RS already continues the cycle, and the
  backoff applies because the follow-up's differenceTooLong is the second reset in a row.
- Tests replace the static through a recorder that answers 0 by default and records every `n`, restored by
  `addTeardownBlock`.

## Edits

1. `AccountStateManager.swift`, after `static var gapWaitTimeout: Double = 2.0`:
```swift
    static var gapWaitTimeout: Double = 2.0

    /// How long the poll waits before the `n`-th differenceTooLong reset in a row of one poll cycle (`n` from
    /// 1; the count starts over after a poll that needed no reset). The first reset runs at once, then 1 s,
    /// doubling up to 60 s (MTContext's reconnect curve), so a server that keeps answering differenceTooLong,
    /// or a reset that keeps getting messages.dialogsNotModified, cannot make the cycle a hot loop. The cycle
    /// never gives up. `Tests/StateSync` replaces it.
    static var consecutiveResetDelay: (Int) -> Double = { n in
        if n <= 1 {
            return 0.0
        }
        return min(60.0, Double(1 << min(n - 2, 6)))
    }
```
2. `AccountStateManager.swift`, `Impl`, after `private var currentChannelOperationsContext: ChannelOperationsContext?`:
```swift
        private var currentChannelOperationsContext: ChannelOperationsContext?

        /// differenceTooLong resets in a row in the running poll cycle, for
        /// `AccountStateManager.consecutiveResetDelay`; a poll that needed no reset sets it back to 0.
        private var consecutiveResetCount: Int = 0
```
3. `AccountStateManager.swift`, `handleResult`'s reset branch: the RS reset call is replaced by
```swift
                        strongSelf.consecutiveResetCount += 1
                        let resetDelay = AccountStateManager.consecutiveResetDelay(strongSelf.consecutiveResetCount)
                        let resetSignal: Signal<Never, NoError>
                        if resetDelay > 0.0 {
                            // Not the first reset in a row in this cycle: wait first. The poll stays at the head of
                            // the queue meanwhile and isUpdating stays true, as for any request this path retries.
                            Logger.shared.log("State", "differenceTooLong: reset \(strongSelf.consecutiveResetCount) in a row in this cycle, waiting \(resetDelay) s first")
                            resetSignal = _internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: differenceTooLongData.pts)
                            |> delay(resetDelay, queue: strongSelf.queue)
                        } else {
                            resetSignal = _internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: differenceTooLongData.pts)
                        }
                        let _ = (resetSignal
                        |> deliverOn(strongSelf.queue)).start(completed: {
```
4. `AccountStateManager.swift`, top of `handleResult`'s non-reset branch:
```swift
                    } else {
                        // A poll that needed no reset: the next differenceTooLong is a first one again.
                        strongSelf.consecutiveResetCount = 0
                        if case .pollDifference = strongSelf.operations.removeFirst().content {
                            let events: AccountFinalStateEvents
```
5. `ResetState.swift`, the `dialogsNotModified` comment and log line:
```swift
            // messages.dialogsNotModified: there is nothing to reset from. Complete without writing: pts stays
            // where it was, so the cycle's next getDifference meets differenceTooLong again and the reset is
            // retried on the consecutive-reset backoff until a chat list arrives (spec section 3 point 6).
            Logger.shared.log("State", "account reset got messages.dialogsNotModified, keeping the state; the next differenceTooLong retries the reset")
```

## Tests

`DifferenceCharacterizationTests.swift`: RS's `testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle` is replaced
by the renamed Q11 test, three new tests and two private helpers:
```swift
    /// Q11 (spec section 3 point 6). When the reset's messages.getDialogs answers messages.dialogsNotModified,
    /// the reset writes nothing, so pts stays 100 and the cycle's next poll meets differenceTooLong again. That
    /// second reset in a row waits consecutiveResetDelay(2) first, gets a chat list, and the cycle ends from
    /// pts 999. Stage 7 ended the cycle at the first dialogsNotModified; before stage 7 the reset never
    /// completed.
    func testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset() {
        let delays = self.recordConsecutiveResetDelays()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsNotModified()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the cycle ended.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 7, "log: \(names)")
        XCTAssertFalse(names.contains(Name.getState))
        XCTAssertEqual(names.indices.filter { names[$0] == Name.getDifference }, [0, 3, 6], "log: \(names)")
        // The reset that got dialogsNotModified wrote nothing: the second poll asks from pts 100 again.
        self.assertGetDifference(3, pts: 100, date: self.baseDate, qts: 5)
        self.assertGetDifference(6, pts: 999, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 120, seq: 10))
        XCTAssertEqual(delays.with { $0 }, [1, 2])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    /// Spec section 3 point 5. A second differenceTooLong in the same cycle gets a second reset, which waits
    /// consecutiveResetDelay(2) first while the poll holds the head of the queue and isUpdating stays true;
    /// then the cycle polls from the second reset's pts and finishes.
    func testTwoDifferenceTooLongInARowResetTwiceThenFinish() {
        let delays = self.recordConsecutiveResetDelays({ n in n >= 2 ? 0.5 : 0.0 })
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        // The second answer is handed over and handled on the manager queue; its reset is now waiting 0.5 s.
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDialogs }.count, 1, "the second reset did not wait: \(self.server.requestNames)")
        XCTAssertEqual(self.isUpdating.values, [true])

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 3))
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 7, "log: \(names)")
        XCTAssertEqual(names.indices.filter { names[$0] == Name.getDifference }, [0, 3, 6], "log: \(names)")
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5)
        self.assertGetDifference(3, pts: 500, date: self.baseDate, qts: 5)
        self.assertGetDifference(6, pts: 999, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 120, seq: 10))
        XCTAssertEqual(delays.with { $0 }, [1, 2])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    /// Spec section 3 point 5. The count of resets in a row starts over after a poll that needed no reset:
    /// differenceTooLong, a reset, a slice, differenceTooLong again. The second reset is a first one again
    /// (consecutiveResetDelay(1)), so it does not wait.
    func testConsecutiveResetCountStartsOverAfterAPollWithoutReset() {
        let delays = self.recordConsecutiveResetDelays()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            intermediateState: StateSyncApi.state(pts: 600, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the cycle ended.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 8, "log: \(names)")
        XCTAssertEqual(names.indices.filter { names[$0] == Name.getDifference }, [0, 3, 4, 7], "log: \(names)")
        self.assertGetDifference(3, pts: 500, date: self.baseDate, qts: 5)
        self.assertGetDifference(4, pts: 600, date: self.baseDate + 10, qts: 5)
        self.assertGetDifference(7, pts: 999, date: self.baseDate + 10, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 120, seq: 10))
        XCTAssertEqual(delays.with { $0 }, [1, 1])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    /// The production backoff (spec section 3 point 5): the first reset of a cycle runs at once, then 1 s,
    /// doubling up to 60 s.
    func testConsecutiveResetDelayDefaultCurve() {
        let delay = AccountStateManager.consecutiveResetDelay
        XCTAssertEqual([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 1000].map(delay), [0.0, 0.0, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 60.0, 60.0, 60.0])
    }

    /// The reset's messages.getPinnedDialogs answer: no pinned chats.
    private func emptyPinnedDialogs() -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))
    }

    /// Replaces `AccountStateManager.consecutiveResetDelay` for this test: records each `n` it is asked for
    /// and answers `delay(n)` (0 unless given, so the test does not sleep). Restored at teardown.
    private func recordConsecutiveResetDelays(_ delay: @escaping (Int) -> Double = { _ in 0.0 }) -> Atomic<[Int]> {
        let calls = Atomic<[Int]>(value: [])
        let original = AccountStateManager.consecutiveResetDelay
        self.addTeardownBlock {
            AccountStateManager.consecutiveResetDelay = original
        }
        AccountStateManager.consecutiveResetDelay = { n in
            let _ = calls.modify { $0 + [n] }
            return delay(n)
        }
        return calls
    }
```

### Expected RED (tests applied, production not)

The test target does not compile: `type 'AccountStateManager' has no member 'consecutiveResetDelay'` (in
`recordConsecutiveResetDelays` and `testConsecutiveResetDelayDefaultCurve`). With RS applied, the request flows of
the retry and two-in-a-row tests already hold; what RB adds is the delay calls (`[1, 2]`, `[1, 1]`), the 0.5 s
wait check and the default curve.

Apply with the applier, from the worktree root:

```sh
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RB --check
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RB --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect the RED below
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RB --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green
```

## Expected count

+3 tests (`testTwoDifferenceTooLongInARowResetTwiceThenFinish`,
`testConsecutiveResetCountStartsOverAfterAPollWithoutReset`, `testConsecutiveResetDelayDefaultCurve`). One test is
renamed (`testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle` ->
`testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`). Executed 383 → 386 in plan order.

## Risks

- `consecutiveResetDelay` is a mutable static closure, like `gapWaitTimeout`; only tests write it, and they restore
  it in a teardown block.
- The 0.5 s check in `testTwoDifferenceTooLongInARowResetTwiceThenFinish` can only miss a broken wait, never fail a
  correct one (the reset cannot start before 0.5 s have passed).
- `delay` uses a plain `Timer`; a suspended app resumes the wait where it was, which is fine for a backoff.
- Rule 5: the counter is an Impl property and the delay a `let`; `handleResult` captures no mutable local.

## Commit message

```
TelegramCore: back off consecutive differenceTooLong resets

A reset that is not the first in a row in its poll cycle waits first:
1 s, doubling up to 60 s, starting over after a poll that needed no
reset. A reset that gets messages.dialogsNotModified writes nothing, so
the next getDifference meets differenceTooLong again and the reset is
retried on that backoff until a chat list arrives (supersedes Q11's
end-the-cycle). AccountStateManager.consecutiveResetDelay is injectable
for Tests/StateSync.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
