# Fix Q13 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q13`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

AccountStateManager.swift:787-970 (pollDifference). The signal is `postbox.transaction {…}` (:799) `|> deliverOn(self.queue)` (:822) `|> mapToSignal { getDifference … }` (:823-914) `|> deliverOn(self.queue)` (:915). It is consumed by `signal.start(next:)` (:917-970), which is the only place the poll operation is removed (:927 reset completion, :932).

The transaction delivers its value (A) and its completion (B) to the manager queue Q as two blocks. If the inner chain finishes on another thread before Q runs B, the result reaches the trailing deliverOn from that thread and is dispatched as block C, behind B. B then completes the whole signal on Q, and deliverOn runs that completion inline (Queue.swift:60-66). Subscriber.putNext ignores a terminated subscriber (Subscriber.swift:152-163), so C is dropped. The poll stays at the head marked running, and replaceOperations (:541-544) and startFirstOperation (:781) keep it there. reset(), pushes and barriers never run again until relaunch.

There are two boundaries:
- Boundary 1: branches that answer without another Q hop: AUTH_KEY_DUPLICATED (:837-848), differenceTooLong (:851-852), the initial-state mismatch (:856-858) and the getState bootstrap (:897-912).
- Boundary 2: `finalStateWithDifference |> deliverOn(queue)` (:865), where the replay transaction (:873-891) finishes before Q runs that deliverOn's completion block.

Pinned by PollResultLossCharacterizationTests (boundary 1, forced).

## Design

This is option (a) of the Q13 report. Delete the trailing `|> deliverOn(self.queue)` (:915). The `next` handler hops itself: `signal.start(next: { d, f, s, r in queue.async { handleResult(d, f, s, r) } })`, with the values captured in the block. A completion that arrives on Q first can no longer drop the result, because the subscriber's state no longer matters once `next` has run.

Why no delivery can be lost now: mapToSignal keeps `executingSignal` set until the inner signal completes (Signal_Meta.swift:41-116). The inner emits its value before its own completion, on the same thread, so the value always reaches `next` before the final completion. Timing does not change. deliverOn's `next` called `queue.async` synchronously on the emitting thread, and so does the new handler: one dispatch from another thread, or inline when already on Q.

Shape: the existing handler body moves unchanged into a local `let handleResult: (Api.updates.Difference?, AccountReplayedFinalState?, Bool, Bool) -> Void = { [weak self] … }`. It sits at the same indentation, so no body line changes and Q1/Q2's edits stay disjoint HEAD text.

This is not the Swift 6.4 miscompile shape. The closure escapes, because the escaping `start(next:)` closure and then `queue.async` capture it. Every value it captures is a `let`: currentEvents, postbox, network, accountPeerId, and the weak self. It captures no mutable local.

Rejected alternative: wrap the existing body in `queue.async { }` inside the `start(next:)` closure. That is equivalent in behaviour but re-indents about 55 lines, so Q1's and Q2's oldTexts could no longer be verbatim HEAD. Option (b) (an order-preserving deliverOn in SwiftSignalKit) is broad and out of scope.

Other operation kinds swept; none has the shape. In each, the value and completion that reach the last deliverOn come from one non-manager thread, so they dispatch FIFO:
- processUpdateGroups: the last deliverOn is inside the inner signal (:1035).
- custom (:1076), processEvents (:1213-1220) and pollCompletion (:1272, :1292): only terminal events are used, or the source is a Postbox transaction.
- replayAsynchronouslyBuiltFinalState (:1313-1346): transaction.
- addAsyncResetChannels (:649-686): transaction plus resetChannels, which never runs on Q.
- The channel-reset replay (:720-765): transaction.

Only pollDifference ends a chain whose completion can run on Q itself. standalonePollDifference (:1487) belongs to another group.

## Behaviour change

In the interleavings where the result used to be lost (boundary 1: an answer that beats one Q hop; boundary 2: a replay that beats the next Q block), the result is now handled:
- the reset runs, or the replay's events are delivered;
- the poll is removed and the queue continues.
Before, the queue was wedged until relaunch, with isUpdating true forever and nothing processed.

In every other interleaving nothing changes: same requests, same Postbox transactions, same isUpdating sequence, and the result reaches Q through exactly one dispatch as before. The signal's completion is no longer delivered to Q, but it had no handler.

## RED (before the production change)

On today's code the flipped test fails deterministically, because the forced interleaving reproduced 20/20 in the Q13 report:
- `XCTAssertEqual(Array(requestNames.prefix(2)), [getDifference, getState])` fails with `("[\"updates.getDifference\"]") is not equal to ("[\"updates.getDifference\", \"updates.getState\"]")`.
- `drainOperationQueue` then fails after 10 s with `signal produced nothing in 10.0 s`.
- `names.count` 1 != 4, and the state still has pts 100, not 500.
- `waitForRequest(getDifference, count: 2)` returns false after 5 s, the second drain times out again, and the request count 1 != 5. The `assertGetDifference(4, …)` call fails with `no request 4`.

It does not hang the process: every wait is bounded, and tearDown drops the held state.

## Risks

- `handleResult` is a local `let` closure with `[weak self]`. It escapes and captures no mutable local, so it is outside the Swift 6.4 miscompile shape. A reviewer who prefers the plain re-indent (body nested in `queue.async { }` inside `start(next:)`) gets identical behaviour, but Q1's and Q2's oldTexts would then have to be taken from the post-Q13 tree.
- The subscription's completion now goes nowhere. Nothing used it before (start(next:) only).
- Re-run the in-process stress loop that found Q13 (followups.md: flow 3 and a difference-replaying test) after landing. Boundary 2 has no deterministic pin, because ScriptedServer cannot gate between two manager-queue blocks. The SwiftSignalKit scratch simulation covers it at operator level only.

## Test edits applied by `apply_fix.py --tests`

### `testDifferenceAnsweredBeforeThePollContinuesIsDroppedAndWedgesTheQueue` in `submodules/TelegramCore/Tests/StateSync/PollResultLossCharacterizationTests.swift`

The pin asserted that the result was dropped and the queue wedged. With the fix, the forced interleaving delivers the result: the reset runs (getState, then getDialogs/getPinnedDialogs), the poll is removed so a barrier completes, and a later reset() polls from the stored state (pts 500). The test is renamed to testDifferenceAnsweredBeforeThePollContinuesIsDelivered, and the class doc now describes the fixed mechanism. isUpdating is deliberately not asserted: it belongs to Q1, which the next commit fixes. DeliverOnOrderingCharacterizationTests (SwiftSignalKit itself) is unchanged.

Replace:

```swift
/// pollDifference's result dropped by `deliverOn` (audit id Q13), pinned as it behaves at 99dfa95c4f.
///
/// `pollDifference` is `transaction |> deliverOn(queue) |> mapToSignal { getDifference … } |> deliverOn(queue)`
/// (`pollDifference` in AccountStateManager.swift, at 99dfa95c4f :799-917). The transaction delivers its value and its completion to the
/// manager's queue as two blocks queued back to back; the first sends the request. When the answer, and
/// everything it runs synchronously, has finished on the engine's thread before the queue runs the
/// second block, the inner signal is already complete, so that completion block ends the whole signal on
/// the manager's queue itself. The last `deliverOn` then runs the completion inline (`Queue.async`,
/// Queue.swift:60-66), ahead of the result it had dispatched to the same queue a moment earlier, and the
/// terminated subscriber drops the result (Subscriber.swift:152-163). The poll operation is never removed.
///
/// A real network round trip is far slower than one queue hop, so this exact interleaving needs the
/// scripted server's instant answers; unforced, it is what makes
/// `testDifferenceTooLongResetsAccountAndStaysUpdating` fail about 2% of the time (22 of 1,200 stress
/// iterations, each with the request log `[updates.getDifference]` and the state untouched). The same shape one
/// boundary later (`finalStateWithDifference |> deliverOn(queue) |> mapToSignal { replay transaction }`,
/// :891-892 at 99dfa95c4f, the replay on the Postbox thread racing the queue's next block) does not depend on the
/// server; it is inferred from the code and was seen once in about 5,000 stress iterations.
final class PollResultLossCharacterizationTests: StateSyncTestCase {
    /// Q13. A getDifference answered before the poll's queue moves on is dropped: no reset, the
    /// state is untouched, isUpdating stays true, and the poll stays at the head of the operation queue
    /// marked running, so neither `reset()` nor a pushed in-order update gets anything done.
    func testDifferenceAnsweredBeforeThePollContinuesIsDroppedAndWedgesTheQueue() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        // The transaction's completion is queued on the manager's queue once its block has finished.
        self.server.answerBeforeCallerContinues(Name.getDifference, after: {
            Postbox.sharedQueue.sync {
            }
        })
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.server.flush()
        self.managerQueueRoundTrip()
        // The reset would have sent updates.getState from the block that received the result.
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100))
        XCTAssertEqual(self.isUpdating.values, [true])

        // The poll stays at the head marked running: replaceOperations keeps running operations
        // (`replaceOperations`) and `startFirstOperation` returns on a running head. Nothing
        // queued behind it runs: not reset()'s new poll, not an in-order push, not a barrier.
        self.fixture.resetStateManager()
        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 5))
        let barrier = self.fixture.observe(self.stateManager.addCustomOperation(Signal<Void, NoError>.single(Void())))
        // Each of these takes a few milliseconds on a working queue.
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(barrier.values.isEmpty)
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100)
        XCTAssertEqual(self.isUpdating.values, [true])
    }
}

```

with:

```swift
/// pollDifference's result reaches the poll however its answer and the manager's queue interleave (audit id
/// Q13, fixed).
///
/// `pollDifference` is `transaction |> deliverOn(queue) |> mapToSignal { getDifference … }` (`pollDifference`
/// in AccountStateManager.swift). The transaction delivers its value and its completion to the manager's queue
/// as two blocks queued back to back; the first sends the request. When the answer, and everything it runs
/// synchronously, has finished on the engine's thread before the queue runs the second block, the inner signal
/// is already complete, so that completion block ends the whole signal on the manager's queue itself. Until the
/// fix a trailing `deliverOn(queue)` then ran that completion inline (`Queue.async`, Queue.swift:60-66), ahead
/// of the result it had dispatched to the same queue a moment earlier, and the terminated subscriber dropped the
/// result (Subscriber.swift:152-163): the poll stayed at the head of the operation queue, marked running, and
/// neither `reset()` nor a pushed update got anything done until relaunch. The `next` handler now hops to the
/// queue with `queue.async` itself, the result captured in the block, so no completion can overtake it.
///
/// A real network round trip is far slower than one queue hop, so this exact interleaving needs the scripted
/// server's instant answers; unforced, it made the differenceTooLong test in DifferenceCharacterizationTests fail
/// about 2% of the time until that test held its answer. The same shape one boundary later (the replay
/// transaction on the Postbox thread racing the queue's next block) did not depend on the server; the same hop
/// covers it.
final class PollResultLossCharacterizationTests: StateSyncTestCase {
    /// Q13. A getDifference answered before the poll's queue moves on is delivered: the reset it asks for runs
    /// (getState, then the dialogs), the poll is removed from the head of the queue, and `reset()` polls again.
    func testDifferenceAnsweredBeforeThePollContinuesIsDelivered() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))))
        // The transaction's completion is queued on the manager's queue once its block has finished.
        self.server.answerBeforeCallerContinues(Name.getDifference, after: {
            Postbox.sharedQueue.sync {
            }
        })
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.server.flush()
        self.managerQueueRoundTrip()
        // The reset sends updates.getState from the block that receives the result.
        XCTAssertEqual(Array(self.server.requestNames.prefix(2)), [Name.getDifference, Name.getState])

        // The barrier sits behind the running poll and completes once the reset removed it.
        self.drainOperationQueue()
        let names = self.server.requestNames
        XCTAssertEqual(Set(names.dropFirst(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertEqual(names.count, 4)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))

        // Nothing is left running at the head: reset() polls again, from the state the reset stored.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 101, seq: 30)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames.count, 5)
        self.assertGetDifference(4, pts: 500, date: self.baseDate + 100, qts: 9)
    }
}

```

### `testDifferenceTooLongResetsAccountAndStaysUpdating` in `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

Comment only: it described Q13 as a live defect. The hold stays, because it is how a real round trip behaves and keeps flow 3 deterministic.

Replace:

```swift
        // The answer is held until the manager queue has run the poll transaction's completion (Q13: an answer
        // that beats that hop is dropped, pinned in PollResultLossCharacterizationTests), as a real round trip does.

```

with:

```swift
        // The answer is held until the manager queue has run the poll transaction's completion, as a real round
        // trip does; PollResultLossCharacterizationTests covers an answer that beats that hop (Q13).

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                |> deliverOn(self.queue)
                
                let _ = signal.start(next: { [weak self] difference, finalState, skipBecauseOfError, resetState in

```

with:

```swift
                
                // Runs on `queue`. There is no trailing `deliverOn(queue)`: it runs an event that arrives on
                // `queue` inline and dispatches one from another thread, so a completion that ended the chain on
                // `queue` overtook the result dispatched there a moment earlier, the terminated subscriber dropped
                // the result and this poll stayed running at the head of the queue for good (Q13). The `next`
                // handler below hops itself, with the result captured in the block.
                let handleResult: (Api.updates.Difference?, AccountReplayedFinalState?, Bool, Bool) -> Void = { [weak self] difference, finalState, skipBecauseOfError, resetState in

```

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                })
            case let .collectUpdateGroups(_, timeout):

```

with:

```swift
                }
                let _ = signal.start(next: { difference, finalState, skipBecauseOfError, resetState in
                    queue.async {
                        handleResult(difference, finalState, skipBecauseOfError, resetState)
                    }
                })
            case let .collectUpdateGroups(_, timeout):

```

## Commit message

```
TelegramCore: hand pollDifference's result to the manager queue with an explicit hop (Q13)

The poll signal ended in `deliverOn(self.queue)`. When the inner chain finished on
another thread before the queue ran the transaction's completion block, that block
completed the whole signal on the queue, deliverOn ran the completion inline ahead of
the result it had just dispatched there, and the terminated subscriber dropped the
result. The poll stayed running at the head of the operation queue, so nothing was
processed again until relaunch (boundary 1: AUTH_KEY_DUPLICATED, differenceTooLong,
state mismatch, getState bootstrap; boundary 2: the replay transaction).

The trailing deliverOn is gone; the `next` handler hops with `queue.async` itself,
carrying the result in the block. The handler body is unchanged, held in a local
closure. PollResultLossCharacterizationTests now pins that the forced interleaving
is delivered (reset runs, queue continues).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
