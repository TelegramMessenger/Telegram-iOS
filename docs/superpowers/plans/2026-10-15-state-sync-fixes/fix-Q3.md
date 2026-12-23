# Fix Q3 (nse group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q3`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

standalonePollDifference maps `updates.differenceTooLong` to `preconditionFailure()` (AccountStateManager.swift:1428-1429 at HEAD). The trap runs on the thread that completes the network request, before any replay, so the process dies and the stored pts never advances.

When the extension synchronizes state, it calls standalonePollDifference for every non-channel push (NotificationService.swift:2045-2059). Every later non-channel push for that account therefore crashes the extension again, until the main app opens and runs its own reset: pollDifference maps tooLong to `_internal_resetAccountState` (:851-852, :919-929).

## Design

Return `.single((nil, nil, false))` and write one log line. The final map turns a nil difference into `true` ("done"), the same outcome as the extension's no-inner-state and state-mismatch branches.

What the extension then does with `true` (NotificationService.swift:2045-2085):
- `true` maps to `.complete()`, so restartIfError never restarts.
- afterCompleted sets pollCompleted.
- pollWithUpdatedContent reads the message from Postbox and finds none, because nothing was fetched.
- The notification shows the push's own (decrypted payload) content, exactly as when a poll fetches nothing.

The stored state is untouched, so the main app's next pollDifference gets differenceTooLong itself and resets the account through its existing path. Each later push costs one getDifference that answers tooLong, which is what it already cost before the trap.

The extension's final map ignores `skipBecauseOfError`. `false` matches the other nothing-to-apply branches; `true` means an AUTH_KEY_DUPLICATED skip.

Alternatives rejected:
- Return `false` (treat it as a slice): restartIfError re-asks until the time budget expires, and then `connectionGaveUp` skips the media fetches. Strictly worse.
- Reset the account in the extension with `_internal_resetAccountState` (getState, top 100 dialogs, one huge transaction that marks every chat with a hole): heavy for the extension's memory and time budget, and it would race the app on the shared database. The spec's DifferencePolicy already has the extension do less than the app (missing inner state = done).
- Adopt the pts that differenceTooLong carries: that would skip updates, i.e. lose data.

## Behaviour change

On differenceTooLong the extension no longer crashes. standalonePollDifference emits `true` and completes, writes nothing (account state and pts/qts/date/seq unchanged), sends no further request, and logs one line: `standalonePollDifference: differenceTooLong, leaving the reset to the app`. The notification is delivered with the push's own content.

The main app is unchanged; it never calls standalonePollDifference. Requests stay at one getDifference per call.

## RED (before the production change)

On today's code the new test traps. Measured on a hand-linked bundle of HEAD's TelegramCore with the new tests, run alone (`bz.sh --test_filter=NotificationExtensionPollCharacterizationTests/testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp`), it ends with `TelegramCore/AccountStateManager.swift:1429: Fatal error` and `Child process terminated with signal 5: Trace/BPT trap` (xctest exit 133). In a full-suite run the trap kills the process and every test after it.

This is a crash, not an assertion failure, so the test and the fix go in one commit. pinFlips is empty: no characterization test pins Q3, because the spec deferred it (it would kill the test process).

After the fix the test passes in 25 of 25 repeated runs. The test is deterministic: the `.single` emits value and completion synchronously, and both reach the queue in FIFO order.

The discriminating assertions are the two `true` results and the unchanged stored state. The request-log assertion is weaker, because a hypothetical asynchronous reset would send getState after it is read.

## Risks

- Until the user opens the app, every non-channel push repeats one getDifference that answers tooLong, and the notification never gets fetched media or custom emoji. That is acceptable compared with a crash, and the app's reset clears it. An extension-side reset was rejected (see design).
- Bootstrapping in the extension with getState alone would adopt a new pts without fetching the gap, which the app would see as lost data. Not proposed.
- The spec's DifferencePolicy row (`differenceTooLong | account reset | preconditionFailure (Q3, until its fix)`) goes stale. Stage 3 must carry "done (leave the reset to the app)" for `.notificationExtension`, or it reintroduces a trap or an extension reset.

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

Placement: Inside NotificationExtensionPollCharacterizationTests (the last class in the file), immediately after testStandalonePollSendsMaxDateAndKeepsStoredDate and before the class's closing brace. Insert right after this anchor, which is unique and verbatim: "        XCTAssertEqual(self.notifiedMessageIds(), [])\n        XCTAssertEqual(self.isUpdating.values, [true])\n    }\n". The code starts with an empty line.

```swift

    /// Q3 (fixed). differenceTooLong ends the extension's poll as done (true) and changes nothing: no reset
    /// request and the stored state untouched, so the next poll asks again from the same pts, and the main
    /// app resets the account on its own next poll. It was `preconditionFailure()`, which crashed the
    /// extension on every non-channel push until the app was opened.
    func testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)
        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5)
        self.assertGetDifference(1, pts: 100, date: Int32.max, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true])
    }

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                        switch difference {
                        case .differenceTooLong:
                            preconditionFailure()
                        default:

```

with:

```swift
                        switch difference {
                        case .differenceTooLong:
                            // Q3: the extension leaves the account reset to the app, whose next poll gets
                            // this answer again because nothing here changes the stored state. Reported as
                            // done, so the extension goes on with the push's own content instead of asking
                            // again until its time budget runs out.
                            Logger.shared.log("State", "standalonePollDifference: differenceTooLong, leaving the reset to the app")
                            return .single((nil, nil, false))
                        default:

```

## Commit message

```
TelegramCore: report differenceTooLong as done in the extension's poll instead of trapping (Q3)

standalonePollDifference hit preconditionFailure() on updates.differenceTooLong. The trap came before
any replay, so the stored pts never moved and every later non-channel push crashed the notification
extension until the app was opened. The extension now ends the poll as done and leaves the stored
state alone: it shows the push's own content, and the app, whose next poll gets the same answer,
resets the account as it already does.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
