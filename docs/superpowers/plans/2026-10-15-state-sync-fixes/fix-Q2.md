# Fix Q2 (queue group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q2`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

A getDifference failing with 406 AUTH_KEY_DUPLICATED is caught before retryRequest (AccountStateManager.swift:836-842) and becomes `skipBecauseOfError` (:847-848). The skip branch (:957-960) only inserts the carried events and starts the next operation. It does not do any of the following:
- clear isUpdating;
- fire significantStateUpdateCompleted;
- complete a pending channel-reset context (which is then orphaned, as in Q1).

The cycle is abandoned with isUpdating true until some later poll ends normally. No test pinned it.

## Design

The skip branch calls `finishPollCycle(events: events)` (added by Q1), so the skip ends the cycle exactly like a final difference.

No retry and no backoff are added. Per the protocol docs the key is dead and a re-login follows, so the minimal change is to stop leaving the cycle open.

Rejected alternative (verdicts' fix sketch): re-queue pollDifference with a backoff, which treats the 406 as transient. That is a policy decision with a loop risk if the error persists.

## Behaviour change

After an AUTH_KEY_DUPLICATED getDifference:
- isUpdating goes false;
- significantStateUpdateCompleted fires once;
- carried events are delivered as before;
- a pending channel-reset context completes.

No request is added, and the stored state is untouched.

## RED (before the production change)

Run with Q13 and Q1 applied. The drain completes on today's code, because the skip removes the poll, so the test fails immediately with no timeout:
- `XCTAssertEqual failed: ("[true]") is not equal to ("[true, false]")`
- `XCTAssertEqual failed: ("0") is not equal to ("1")`

The request log (one getDifference, no retry) and the untouched state already pass.

## Risks

- Clearing isUpdating on a dead-key skip lets AccountTaskManager start tasks that will fail the same way until the logout arrives. That is the task's chosen cycle end; with a backoff/retry instead, the cycle would stay open longer.
- The scripted 406 reaches the caller directly. A real engine may first run its own soft-auth-reset path (networkSessionSoftAuthReset → didReceiveSoftAuthResetError, which only logs), which the scripted server does not model.

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

Placement: DifferenceCharacterizationTests.swift, inside `DifferenceCharacterizationTests`, directly before the `    /// Flow 14, the ordering contract` doc comment (after the Q1 commit's testDifferenceTooLongAfterASliceDeliversTheSliceEvents).

```swift
    /// Q2. A getDifference refused with AUTH_KEY_DUPLICATED is skipped, not retried, and the skip ends the
    /// poll cycle as a final difference does: isUpdating clears and significantStateUpdateCompleted fires
    /// once. The stored state is untouched. Until the fix the cycle was abandoned with isUpdating still true.
    func testAuthKeyDuplicatedEndsTheCycle() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .error(code: 406, text: "AUTH_KEY_DUPLICATED"))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the skip removed it.
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100))
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }


```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                            } else if skipBecauseOfError {
                                if !events.isEmpty {
                                    strongSelf.insertProcessEvents(events)
                                }
                            } else {

```

with:

```swift
                            } else if skipBecauseOfError {
                                strongSelf.finishPollCycle(events: events)
                            } else {

```

## Commit message

```
TelegramCore: end the poll cycle when getDifference is skipped for AUTH_KEY_DUPLICATED (Q2)

The skip path delivered the carried events and moved on, but left isUpdating true,
never fired significantStateUpdateCompleted and left a pending channel-reset
context waiting. It now ends the cycle through finishPollCycle, like a final
difference. New test: a 406 AUTH_KEY_DUPLICATED getDifference ends the cycle
without a retry.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
