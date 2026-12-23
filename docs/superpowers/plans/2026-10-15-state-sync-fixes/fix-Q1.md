# Fix Q1 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q1`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

After differenceTooLong, the reset completion (AccountStateManager.swift:921-930) only does `operations.removeFirst()` + `startFirstOperation()`. Compared with the final-difference branch (:943-955), it never does any of the following:
- clear `currentIsUpdatingValue`, which is written false only at :763, :772 and :953. isUpdating stays true, AccountTaskManager stays gated and "Updating…" stays up.
- fire `significantStateUpdateCompletedPipe` (:764, :773, :954).
- deliver `currentEvents`, the events carried from earlier differenceSlices. They are dropped.
- touch `currentChannelOperationsContext`. A pending channel-reset context (started from another process's invalidated records at the start of the poll, or by a slice's channelTooLong) keeps canComplete == false. Its resets finish into an orphaned context that some later cycle completes.

Pinned by DifferenceCharacterizationTests.testDifferenceTooLongResetsAccountAndStaysUpdating (isUpdating [true], no significant update).

## Design

Add `private func finishPollCycle(events:)`. It is the final-difference end (:944-955) moved verbatim:
- with a pending context: canComplete = true, fold the events into it, then checkChannelOperationsCompletion;
- otherwise: insertProcessEvents, isUpdating = false and significantStateUpdateCompleted.

The default branch now calls it, so its behaviour is unchanged. The reset completion calls `finishPollCycle(events: currentEvents)` before `startFirstOperation()`. This gives the tooLong chain exactly the normal end, and Q2 reuses it. No follow-up poll is queued, which is unchanged.

A pending context is completed, not discarded. Its replay is the same `skipVerification: true` replay the normal path runs, and isUpdating clears when it finishes. resetChannels writes no account State (no UpdateState op), so it cannot undo the account reset's pts. Incoming-message notifications are filtered in-transaction (StateReplay.swift:535-542), so a top message the account reset already stored is not notified again.

Rejected alternative: dispose the context and clear its invalidatedChannels records. addAsyncResetChannels re-marks records with the current validity marker (:634-643), so this process never resumes them. Resets started on a cold launch from another process's records would be dropped, and those channels would stay stale until their next update or the next launch.

## Behaviour change

After a differenceTooLong reset:
- isUpdating goes false. AccountTaskManager starts its tasks; read-state, pinned, notification-settings and contact sync start.
- significantStateUpdateCompleted fires once (ContactSyncManager presence refresh).
- Events carried from earlier slices of the chain are delivered once: notifications, pollStateUpdateCompletion ids, deletions, qts ack and so on.
- A pending channel-reset context completes after the reset. With resets still in flight, isUpdating clears only when they are replayed, as on the normal path.

No new requests, no change to the reset's own writes. The final-difference path is unchanged (same code, moved).

## RED (before the production change)

Run with Q13 already applied.

Flipped flow 3 (the drain completes on today's code, because the reset completion removes the poll):
- `XCTAssertEqual failed: ("[true]") is not equal to ("[true, false]")`
- `XCTAssertEqual failed: ("0") is not equal to ("1")`

New testDifferenceTooLongAfterASliceDeliversTheSliceEvents:
- `waitForNotification` fails after 10 s with `condition not met; recorded 0 values`. The carried slice events are dropped, so processEvents never runs. The drain then completes.
- `notifiedMessageIds()` `[]` != `[[101]]`.
- isUpdating `[true]` != `[true, false]`.
- significant 0 != 1.

The request log and state assertions already pass today.

## Risks

- Completing a context whose snapshots predate the account reset replays it with skipVerification. For a channel that both the account reset (top-100 dialogs) and the context fetched, an older getPeerDialogs answer can write an older channel pts, read state or synchronizedUntil after the reset's newer one. This is the C1 shape; it self-heals through the next gap poll. The alternative (discard the context and clear its records) loses cold-launch channel resets instead.
- The new events test observes delivery through notifications. That needs messagesForNotification to still build a batch for user 200 after the reset has rewritten the chat list. By reading the code it does: addHole only indexes holes and does not remove messages, the seeded notification settings are untouched by an empty dialogs answer, and inclusion is not consulted. If a run shows no notification, use the fallback assertion rather than a different fix: the ids of a pollStateUpdateCompletion() barrier subscribed right after resetStateManager(), with help.test scripted, must be [101] (today they are []).
- Renaming the test makes the plan docs (historical) and the Q13 report title name the old test.

## Test edits applied by `apply_fix.py --tests`

### `testDifferenceTooLongResetsAccountAndStaysUpdating` in `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

The doc and the name described the defect. Renamed to testDifferenceTooLongResetsAccountAndEndsTheCycle.

Replace:

```swift
    /// Flow 3, pins Q1. differenceTooLong resets the account (getState, then the first dialogs page and
    /// the pinned dialogs) and adopts getState's state, ignoring the pts the difference carried. The poll
    /// cycle never ends: isUpdating stays true and significantStateUpdateCompleted never fires.
    func testDifferenceTooLongResetsAccountAndStaysUpdating() {

```

with:

```swift
    /// Flow 3, Q1 fixed. differenceTooLong resets the account (getState, then the first dialogs page and
    /// the pinned dialogs) and adopts getState's state, ignoring the pts the difference carried. The reset
    /// ends the poll cycle as a final difference does: isUpdating clears and significantStateUpdateCompleted
    /// fires once.
    func testDifferenceTooLongResetsAccountAndEndsTheCycle() {

```

### `testDifferenceTooLongResetsAccountAndStaysUpdating` in `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

The Q1 pin. finishPollCycle runs in the reset completion before startFirstOperation, and the drain barrier starts after it, so both values are recorded deterministically by the time the drain returns.

Replace:

```swift
        // Q1: the cycle is never finished.
        XCTAssertEqual(self.isUpdating.values, [true])
        XCTAssertTrue(self.significantUpdates.values.isEmpty)

```

with:

```swift
        // Q1: the reset ends the cycle.
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)

```

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

Placement: DifferenceCharacterizationTests.swift, inside `DifferenceCharacterizationTests`, directly before the `    /// Flow 14, the ordering contract` doc comment (i.e. right after testDifferenceTooLongResetsAccountAndEndsTheCycle).

```swift
    /// Q1. Events carried from a differenceSlice are delivered when the next getDifference answers
    /// differenceTooLong and the reset ends the chain; until the fix they were dropped with the cycle.
    func testDifferenceTooLongAfterASliceDeliversTheSliceEvents() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getState, .result(StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.fixture.resetStateManager()

        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(Array(names.prefix(3)), [Name.getDifference, Name.getDifference, Name.getState])
        XCTAssertEqual(Set(names.dropFirst(3)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertEqual(names.count, 5)
        self.assertGetDifference(1, pts: 150, date: self.baseDate + 10, qts: 5)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 500, qts: 9, date: self.baseDate + 100, seq: 30))
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)]])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }


```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
        private func startFirstOperation() {
            guard let operation = self.operations.first else {

```

with:

```swift
        /// Ends a getDifference cycle, however its chain ended. A pending channel-reset context takes the events
        /// and ends the cycle once its resets are replayed; otherwise the events are queued and the cycle ends here.
        private func finishPollCycle(events: AccountFinalStateEvents) {
            if let currentChannelOperationsContext = self.currentChannelOperationsContext {
                currentChannelOperationsContext.canComplete = true
                currentChannelOperationsContext.events = currentChannelOperationsContext.events.union(with: events)
                
                self.checkChannelOperationsCompletion()
            } else {
                if !events.isEmpty {
                    self.insertProcessEvents(events)
                }
                self.currentIsUpdatingValue = false
                self.significantStateUpdateCompletedPipe.putNext(Void())
            }
        }
        
        private func startFirstOperation() {
            guard let operation = self.operations.first else {

```

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                            if case .pollDifference = strongSelf.operations.removeFirst().content {
                                strongSelf.startFirstOperation()
                            }
                        })

```

with:

```swift
                            if case .pollDifference = strongSelf.operations.removeFirst().content {
                                // The reset ends the chain: the cycle ends as after a final difference (Q1).
                                strongSelf.finishPollCycle(events: currentEvents)
                                strongSelf.startFirstOperation()
                            }
                        })

```

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                                default:
                                    if let currentChannelOperationsContext = strongSelf.currentChannelOperationsContext {
                                        currentChannelOperationsContext.canComplete = true
                                        currentChannelOperationsContext.events = currentChannelOperationsContext.events.union(with: events)
                                        
                                        strongSelf.checkChannelOperationsCompletion()
                                    } else {
                                        if !events.isEmpty {
                                            strongSelf.insertProcessEvents(events)
                                        }
                                        strongSelf.currentIsUpdatingValue = false
                                        strongSelf.significantStateUpdateCompletedPipe.putNext(Void())
                                    }
                                }

```

with:

```swift
                                default:
                                    strongSelf.finishPollCycle(events: events)
                                }

```

## Commit message

```
TelegramCore: end the poll cycle after a differenceTooLong reset (Q1)

The reset completion removed the poll and started the next operation, but never
cleared isUpdating, never fired significantStateUpdateCompleted, dropped the events
carried from earlier slices and left a pending channel-reset context waiting
forever. After a long absence the app stayed "Updating…" and AccountTaskManager
stayed gated until an unrelated poll.

The final-difference end moves into finishPollCycle(events:) unchanged, and the
reset completion calls it with the carried events. A pending channel-reset context
is completed the same way as after a final difference.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
