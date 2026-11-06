# Task C1: fail a state-sync test whose Postbox outlives it; symbol cites in the fixture

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C1`.

## Goal

`StateSyncTestCase.tearDown` fails a test whose Postbox is still retained after `StateSyncFixture.close()`,
unless the test names why with `retainedPostboxAtCloseReason`. The failure lists the requests the scripted server
still held when the test ended. The fixture's stale `Account.swift:<lines>` cites become symbol references.
(Followups: "Harness and pins", bullets on `close()` and on `makeStateManager`'s doc.)

## Today

- `Tests/StateSync/StateSyncTestCase.swift:51-63`: `tearDown` calls `server?.dropHeld()`, releases the recorders,
  the manager and the network, then `let _ = self.fixture?.close()` (`:58-59`, "only StateSyncFixtureTests asserts
  it"). A retained Postbox goes unnoticed.
- `Tests/StateSync/StateSyncFixture.swift:447-487`: `close()` returns whether the Postbox was released within 5 s
  and removes the directory either way.
- Why an unanswered request retains the Postbox for good: `ScriptedServer.add` returns
  `ActionDisposable { [weak self] in self?.cancel(entry) }` (`ScriptedServer.swift:451-453`), which holds the entry
  and so the `NetworkEngineRequest`; the request's `completed` closure holds the subscriber
  (`Network.request`, `Sources/Network/Network.swift:1420-1452`); SwiftSignalKit's `Subscriber` holds its
  disposable until it terminates (`Subscriber.assignDisposable`, `SSignalKit/SwiftSignalKit/Source/Subscriber.swift:90-100`).
  `dropHeld()` (`ScriptedServer.swift:279-283`) only empties `held`, so the cycle, and every downstream closure that
  captured the Postbox, stays.
- Stale cites: `StateSyncFixture.swift:48` and `:54` say `Account.swift:305-316` (the `openPostbox` call in
  `accountWithId` is at 306-317), `:56` says `Account.swift:1801-1812` (`standaloneStateManager`'s `openPostbox`,
  now 1799-1810), `:412` says `Account.swift:1914-1925` (its `AccountStateManager(` call, now 1912-1921).

## Design

- One per-test opt-out, a reason string: `var retainedPostboxAtCloseReason: String?` on `StateSyncTestCase`
  (XCTest makes a fresh instance per test, so it starts nil every time). Nil and retained: `XCTFail` naming the
  requests held when the test ended, read with `server.heldNames` before `dropHeld()` empties the list.
- No test is opted out in advance. At HEAD every `.hold` the suite scripts is released by its test
  (`ChannelSyncCharacterizationTests:182/194`, `DifferenceCharacterizationTests:101-119, 373/380, 404/414`,
  `PushCharacterizationTests:250/259`, `StateBarrierCharacterizationTests:28/37`, `ResetGhostTailTests:175/182`,
  `ChatListHoleFillTests:114/124`, `StoredMessageConfirmationTests:84/95`, `HistoryFillReconciliationTests:258/269,
  287/293, 313/323`) or its subscriber disposed (`HistoryFillReconciliationTests:376-382`,
  `ScriptedNetworkTests.testUnscriptedRequestIsHeldNotAnswered`). The followups named "the Q13 pin" as an opt-out:
  that was before 69939c45c0; `PollResultLossCharacterizationTests` now ends with its poll removed and needs none.
- Cites name the symbol, not lines: every edit of `Account.swift` moved them.
- Rejected: opting out automatically whenever requests are held at the end. Accidental unscripted requests are held
  too (`ScriptedServer.unscripted`), and surfacing those is the point of the check.
- Rejected: making `dropHeld()` fail the held requests. `retryRequest` would send them again (unscripted, held
  again) and the chains would keep running after the test.
- Rejected: an assertion inside `close()`. `StateSyncFixtureTests` (a plain `XCTestCase`) already asserts its result
  itself, and the opt-out belongs to the test, not to the fixture.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C1 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C1 --tests
```
There is no `--prod` step: area C changes test code only.

1. `submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift`, replace

```swift
    var significantUpdates: SignalRecorder<Void>!
```

   with

```swift
    var significantUpdates: SignalRecorder<Void>!

    /// Why this test may end with its Postbox still retained, or nil (the default): then tearDown fails
    /// when the Postbox outlives `close()`. A request left unanswered keeps its subscriber chain, and the
    /// Postbox that chain captured, alive for good: the scripted server's disposable holds the request,
    /// the request's completion holds the subscriber, and the subscriber holds the disposable until it
    /// terminates. A test that leaves work in flight on purpose names it here.
    var retainedPostboxAtCloseReason: String?
```

2. `submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift`, replace

```swift
    override func tearDown() {
        self.server?.dropHeld()
```

   with

```swift
    override func tearDown() {
        // Read before they are dropped: what a retained Postbox most likely hangs on.
        let heldAtEnd = self.server?.heldNames ?? []
        self.server?.dropHeld()
```

3. `submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift`, replace

```swift
        // False when a test leaves a request in flight on purpose; only StateSyncFixtureTests asserts it.
        let _ = self.fixture?.close()
```

   with

```swift
        if let fixture = self.fixture {
            let released = fixture.close()
            if !released && self.retainedPostboxAtCloseReason == nil {
                XCTFail("the Postbox was still retained 5 s after close(); requests held when the test ended: \(heldAtEnd). Answer what the test leaves in flight, or set retainedPostboxAtCloseReason if it does so on purpose")
            }
        }
```

4. `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`, replace

```swift
/// account's (`accountWithId`, Account.swift:305-316) with TelegramCore's seed configuration, and a
```

   with

```swift
/// account's (the `openPostbox` call in `accountWithId`, Account.swift) with TelegramCore's seed configuration, and a
```

5. `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`, replace

```swift
        /// `accountWithId` for the main app (`supplementary == false`), Account.swift:305-316.
```

   with

```swift
        /// `accountWithId`'s `openPostbox` call for the main app (`supplementary == false`), Account.swift.
```

6. `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`, replace

```swift
        /// `standaloneStateManager` (notification extension), Account.swift:1801-1812.
```

   with

```swift
        /// `standaloneStateManager`'s `openPostbox` call (notification extension), Account.swift.
```

7. `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`, replace

```swift
    /// Builds the real manager with what `standaloneStateManager` passes (Account.swift:1914-1925)
```

   with

```swift
    /// Builds the real manager with what `standaloneStateManager` passes to `AccountStateManager(...)` (Account.swift)
```

8. `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`, replace

```swift
    /// closures capture the postbox strongly); a `retryRequest` loop is mid-backoff. A test that
    /// leaves a request stalled on purpose drops its manager reference, has the scripted server
    /// release held answers, and ignores the result. The directory is removed either way.
```

   with

```swift
    /// closures capture the postbox strongly); a `retryRequest` loop is mid-backoff.
    /// `StateSyncTestCase.tearDown` fails the test on false unless it set `retainedPostboxAtCloseReason`,
    /// which a test that leaves a request stalled on purpose does. The directory is removed either way.
```

## Tests

No new test: the check runs in every `StateSyncTestCase` teardown. Run the whole target:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: all green, as before. If a test now fails with "the Postbox was still retained 5 s after close()",
read the held list in the message and do exactly one of these, in that test only (never production):

1. The test leaves that request unanswered on purpose (its comments say so): add
   `self.retainedPostboxAtCloseReason = "<the request it leaves in flight>"` as the test's first line.
2. The request is one the test never scripted (it is in `server.unscripted`) and answering it keeps every other
   assertion of the test true: script the answer (`self.server.on(...)`) in that test.
3. The held list is empty (something else keeps the Postbox: a timer, a detached signal): set
   `self.retainedPostboxAtCloseReason = "retention under investigation"` and report the test as an open issue.

Name every test you change, and why, in the commit body. Tests added by areas D, A and B run under this check too.
The likeliest first to trip is B2's `ResetBackoffTeardownTests` (it releases its manager while a reset waits out its
backoff): if it fails here, that is evidence the cancelled reset still holds a chain; report it against B2 rather than
opting the test out.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 474 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests (the suite's count is unchanged).

## Risks

- `close()` waits up to 5 s for the release. Detached work a test starts last (a history fill's follow-up started
  with `startStandalone`) normally ends within milliseconds; on a heavily loaded machine a borderline test could
  fail here, and the message then names no held request (case 3 above).
- The failure is reported from `tearDown`, so Xcode attributes it to the test, at the `XCTFail` line in
  `StateSyncTestCase.swift`, not at a line of the test.

## Area C coverage of the followups list

What each item the follow-up plan asked area C to check became, at HEAD 2ffe3d39aa:

| Item | Result |
|---|---|
| In-batch pts/qts ordering | C2 |
| Own-presence-only batch queues processEvents | C2 |
| qts acknowledgement (exactly one messages.receivedQueue) | C2 |
| Q12: barrier still empty after the FIRST push | Moot since the Q12 fix b7fde4f7b8: the reset's replay starts the idle queue, so no push is involved; `ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and `testUpdateForChannelWithoutStateInDifferenceResetsChannel` assert that a barrier added with no push completes and the post is notified once |
| C2: assert the channels.getMessages payload | Already pinned: `ChannelSyncCharacterizationTests.testViewPollStoresFetchedReplyTarget` (also `testStandaloneChannelPollStoresFetchedReplyTarget`, `testChannelResetStoresFetchedReplyTarget`, `testSynchronousChannelResetRequestsReplyTargetOnce`) |
| Flow 3 dropped events | Already pinned by the Q1 fix: `DifferenceCharacterizationTests.testDifferenceTooLongAfterASliceDeliversTheSliceEvents` |
| `close()` fails on retention unless opted out | C1 |
| `makeStateManager`'s stale cite | C1 |
| G1 per-site tests (five of seven) and the dedup test | C3 |
| G2 edge cases | C4 |
| Q4 delivery-order barrier test | C5 |
| Q9 window test | C5 (passes at HEAD; the exact double-replay interleaving cannot be forced, see C5) |
| Q13-extension path of `standalonePollDifference` itself | Not drafted: not forceable (below) |
| StoryUpdateEventTests names the lost push | C6 |
| Monoforum history fill | C7 |
| Channel deletion path vs plain deletion | C8 |
| `.download` preload confirmation path | C9 (the scripted server's worker sessions gain scripted answers) |

**Why the Q13-extension path is not drafted.** The loss needs `finalStateWithDifference |> deliverOn(queue)`
(`AccountStateManager.swift:1528-1529`) to enqueue its value block A and its completion block B on the manager queue,
A to start the replay transaction on the Postbox queue, and that transaction to deliver its result before B runs.
A and B are enqueued back to back by one emission and run back to back; the only code between them is A itself,
which starts the transaction and returns. No scripted answer, `answerBeforeCallerContinues` barrier, Postbox gate or
manager-queue block can run between A and B, and a gate on the Postbox only delays the transaction, the opposite of
what is needed. Forcing it would take a production hook. The operator contract the fix relies on stays pinned by
`DeliverOnOrderingCharacterizationTests.testHopInsideTheLastInnerSignalKeepsTheValue`.

## Commit message

```
TelegramCore tests: fail a state-sync test whose Postbox outlives it

StateSyncTestCase.tearDown ignored StateSyncFixture.close()'s result, so a
request a test forgot to answer kept its subscriber chain, and the Postbox,
alive unnoticed. A test now fails on retention unless it names why in
retainedPostboxAtCloseReason; the failure lists the requests still held.
The fixture's Account.swift cites name symbols instead of stale lines.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
