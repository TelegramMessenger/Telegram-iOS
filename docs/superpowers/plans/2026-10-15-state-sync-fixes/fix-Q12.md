# Fix Q12 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q12`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

checkChannelOperationsCompletion's asynchronous replay completion (AccountStateManager.swift:751-765) does this:
1. clears the context;
2. calls `insertProcessEvents(mergedEvents)` (:760);
3. sets isUpdating false and fires significant (:763-764).

It never calls `startFirstOperation()`. On an idle queue, insertProcessEvents (:1504-1523) puts the processEvents at index 0, unstarted. `addOperation(.last)` on a non-empty queue does not start anything (:598-603). So the events and every operation queued after them wait until something else calls startFirstOperation:
- the merge path of a second push (:479);
- `addOperation(.first)` (:592-594);
- reset() (:435).

The synchronous branch (:766-774) is followed by startFirstOperation in all of its callers. Pinned by ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference: the barrier does not run and the post is not notified until two pushes arrive.

## Design

Call `strongSelf.startFirstOperation()` at the end of that completion, after the isUpdating and significant writes, so their order is unchanged. This is safe in every queue state:
- When the head is running (a pollDifference in flight, Q9's mid-difference case, or a running gap wait), it returns.
- Otherwise it starts the head, which on an idle queue is the inserted processEvents.

The sync branch is left alone, because its callers (pollDifference's end, now finishPollCycle followed by startFirstOperation) already start the queue.

## Behaviour change

After an asynchronous channel reset is replayed, its events (merged with the difference's, carried in the context) are delivered at once, and operations queued afterwards run without waiting for a push. Visible effects: the reset's new posts are notified right away, and barriers and custom operations queued meanwhile complete. No new requests.

## RED (before the production change)

Run with Q13, Q1, Q2 and Q11 applied. On today's code:
- `waitForNotification(of: 15)` fails after 10 s with `condition not met; recorded N values` (only the difference's empty batches, if any);
- `drainOperationQueue` fails after 10 s with `signal produced nothing in 10.0 s`;
- `notifiedMessageIds()` `[]` != `[[15]]`.

The earlier assertions (isUpdating [true, false], one significant update, request log, record cleared, channel state 60/60/15) are unchanged and pass.

## Risks

- startFirstOperation now also runs when the replay completes while a pollDifference is in flight (Q9). It returns on the running head, so no change there. Q9's double replay, if it happens, now also starts the queue, which is harmless.
- Removing seedUserChat(200) slightly changes the test's Postbox contents. The user was only referenced by the typing pushes.

## Test edits applied by `apply_fix.py --tests`

### `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` in `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

The doc paragraph described Q12 as live. The user seed only served the two typing pushes that unblocked the queue, and the fixed test no longer sends them.

Replace:

```swift
    /// Flow 10, C1 shape, and Q12 (found while planning). An updateChannelTooLong inside a difference starts
    /// an asynchronous channel reset (one messages.getPeerDialogs per channel, an invalidated-channel
    /// record persisted first). The difference completes without it; isUpdating stays true until the reset
    /// is replayed, unverified, after which the record is cleared.
    ///
    /// Q12: that replay queues its events without starting the queue. With the queue otherwise idle,
    /// nothing runs, and a later operation waits too, until the second push afterwards: the first push
    /// appends an update batch (not started, the queue is not empty), the second merges into it, and the
    /// merge path calls startFirstOperation.
    func testChannelTooLongInDifferenceResetsChannelAfterTheDifference() {
        // The typing pushes at the end need a known user.
        self.seedUserChat(200)
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)

```

with:

```swift
    /// Flow 10, C1 shape, and Q12 (fixed). An updateChannelTooLong inside a difference starts
    /// an asynchronous channel reset (one messages.getPeerDialogs per channel, an invalidated-channel
    /// record persisted first). The difference completes without it; isUpdating stays true until the reset
    /// is replayed, unverified, after which the record is cleared.
    ///
    /// Q12: that replay queues its events and starts the queue, which is otherwise idle, so they are delivered
    /// at once and a later operation runs. Until the fix the queue was not started, and nothing ran until the
    /// second push afterwards (the merge path of the second push called startFirstOperation).
    func testChannelTooLongInDifferenceResetsChannelAfterTheDifference() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)

```

### `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` in `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

The Q12 pin: with no push, the barrier now completes and post 15 is notified, exactly once. The rest of the test (C1 shape, invalidated record, channel state) is unchanged.

Replace:

```swift
        // Q12: a barrier added now does not run, and the reset's post is not notified.
        let barrier = self.fixture.observe(self.stateManager.addCustomOperation(Signal<Void, NoError>.single(Void())))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(barrier.values.isEmpty, "Q12 no longer reproduces: the queue ran by itself")
        XCTAssertFalse(self.notifiedMessageIds().joined().contains(self.messageId(channel, 15)))

        self.server.push(StateSyncApi.updateShort(StateSyncApi.updateUserTyping(userId: 200), date: self.baseDate + 4))
        self.server.push(StateSyncApi.updateShort(StateSyncApi.updateUserTyping(userId: 200), date: self.baseDate + 4))
        barrier.wait { $0.count == 1 }
        self.waitForNotification(of: self.messageId(channel, 15))
    }

```

with:

```swift
        // Q12: with no push, the reset's post is notified once and a barrier added now completes.
        self.waitForNotification(of: self.messageId(channel, 15))
        self.drainOperationQueue()
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(channel, 15)]])
    }

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                    strongSelf.currentIsUpdatingValue = false
                    strongSelf.significantStateUpdateCompletedPipe.putNext(Void())
                })

```

with:

```swift
                    strongSelf.currentIsUpdatingValue = false
                    strongSelf.significantStateUpdateCompletedPipe.putNext(Void())
                    // The events were inserted at the head of a queue that may be idle (Q12).
                    strongSelf.startFirstOperation()
                })

```

## Commit message

```
TelegramCore: start the operation queue after an async channel reset is replayed (Q12)

The replay completion inserted its processEvents at the head of a possibly idle
queue without starting it, so those events and every operation queued later
waited until a second push (or reset()) restarted the queue. It now calls
startFirstOperation, which does nothing while another operation is running.
ChannelSyncCharacterizationTests' Q12 part now pins that the post is notified
and a barrier completes with no push.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
