# Fix Q4 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q4`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

In the processUpdateGroups completion, `finalState.shouldPoll` is set by a `.reset` group in the batch or by a channel poll's CHANNEL_PRIVATE/INVALID (:1049-1057). The replay has already committed, but the branch queues only `AccountFinalStateEvents(displayAlerts:)` (:1050-1055) before replaceOperations(pollDifference). Everything else is lost, and pts already advanced so the poll does not bring it again:
- incoming-message notifications and pollCompletion ids;
- calls and call signaling, group calls, typing, webpages, stories;
- deletions;
- the qts ack;
- premium/config refresh, wallet and stars events.

Pinned by PushCharacterizationTests.testResetInBatchCommitsButDropsEvents.

## Design

Queue the full `AccountFinalStateEvents(state: replayedState)` when it is non-empty, at the same place, before replaceOperations. This is the same shape the branch used for displayAlerts and that pollDifference's mismatch path uses (:962-965).

replaceOperations (:531-585) keeps queued processEvents behind the new pollDifference, so the batch's events run right after the forced poll. Two things follow:
- If no pollCompletion barrier is queued, they run before the poll's own events: insertProcessEvents puts the poll's events after the existing processEvents (:1512-1514).
- If a barrier is queued, the poll's events run first.

Rejected alternative: insert the events after replaceOperations so they run before the poll. insertProcessEvents would then place this batch's events ahead of older processEvents that replaceOperations moved behind the poll, inverting their order. Changing replaceOperations' ordering is broader and belongs to stage 4's gapWait/queue work.

## Behaviour change

A committed batch whose final state asks for a poll now delivers all its events, not only display alerts:
- in-app notifications and pollStateUpdateCompletion ids;
- call updates and signaling to CallSessionManager;
- group-call updates, typing, link-preview updates, story updates;
- deletedMessages, thread read states, externallyUpdatedPeerIds;
- the applied-qts ack;
- updateConfig/isPremium, stars, wallet and auction notifications, reportMessageDelivery.

They are delivered after the forced getDifference completes. Requests and Postbox writes are unchanged, apart from what processEvents itself does: the notification read transaction, and receivedQueue/reportMessageDelivery when present.

## RED (before the production change)

Run with every earlier fix applied. On today's code the test fails immediately after the drain, with no timeout: `XCTAssertEqual failed: ("[]") is not equal to ("[[...101...]]")`. The request log, the getDifference arguments (pts 101), the stored message, pts 101 and the isUpdating sequence `[true, false, true, false]` are unchanged and pass.

## Risks

- The events arrive one getDifference later than a non-polling batch's, the same delay displayAlerts had. When a pollStateUpdateCompletion barrier is queued, the poll's events are delivered before the batch's (older) ones. That could reorder call-state updates for the same call or send a lower receivedQueue max_qts after a higher one. This is rare, and less harmful than dropping them, which is what happens today.
- AccountFinalStateEvents.init(displayAlerts:…) keeps its other callers; nothing else becomes unused.

## Test edits applied by `apply_fix.py --tests`

### `testResetInBatchCommitsButDropsEvents` in `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

The doc and the name described the defect. Renamed to testResetInBatchCommitsAndDeliversEvents.

Replace:

```swift
    /// Flow 7, pins Q4. A session reset in the same batch as a real update: the batch is applied and
    /// committed, then a getDifference is forced, and the batch's events are never dispatched (the
    /// difference does not bring them again, pts already moved).
    func testResetInBatchCommitsButDropsEvents() {

```

with:

```swift
    /// Flow 7, Q4 fixed. A session reset in the same batch as a real update: the batch is applied and
    /// committed, then a getDifference is forced, and the batch's events are delivered (the difference does
    /// not bring them again, pts already moved). They are queued before the forced poll replaces the queue,
    /// which keeps them behind the new poll, so they run after it.
    func testResetInBatchCommitsAndDeliversEvents() {

```

### `testResetInBatchCommitsButDropsEvents` in `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

The Q4 pin: the committed batch's message is now notified once. The processEvents sits behind the forced poll, and the test's drain barrier is appended after it, so the notification is recorded before the drain returns.

Replace:

```swift
        // Q4: stored, never notified.
        XCTAssertTrue(self.notifications.values.isEmpty)

```

with:

```swift
        // Q4: stored and notified once.
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)]])

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                                if let replayedState = replayedState {
                                    let events = AccountFinalStateEvents(state: replayedState)
                                    if !events.displayAlerts.isEmpty {
                                        strongSelf.insertProcessEvents(AccountFinalStateEvents(displayAlerts: events.displayAlerts))
                                    }
                                }

```

with:

```swift
                                if let replayedState = replayedState {
                                    // The replay is committed and pts moved past it, so the poll below does not bring
                                    // these events again: deliver all of them, not only the alerts (Q4).
                                    let events = AccountFinalStateEvents(state: replayedState)
                                    if !events.isEmpty {
                                        strongSelf.insertProcessEvents(events)
                                    }
                                }

```

## Commit message

```
TelegramCore: deliver a committed batch's events when it forces a getDifference (Q4)

When a pushed batch's final state asked for a poll (a session reset or
updatesTooLong in the batch, or a channel poll's CHANNEL_PRIVATE/INVALID), the
replay was committed but only its display alerts were queued: notifications,
call signaling, deletions, typing, webpages, stories and the qts ack were lost,
and the poll did not bring them again because pts had moved. All of the replay's
events are now queued before the forced poll.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
