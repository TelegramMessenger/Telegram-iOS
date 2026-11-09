# Task LIM: send `pts_total_limit` on every `getDifference` (app and extension)

Area D. Plan order: CONF → RS, RB, RC, RG → LF → F1..Fn → **LIM** → DBG → LOG → DOCS.
Apply with `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py <repo root> LIM --tests`, run the
suite (RED below), then `… LIM --prod`, run it again (all green).

## Goal

Both pollers send `pts_total_limit` (flags.0) with every `updates.getDifference`, slices included (spec section 5).
The value is the app-configuration key `pts_total_limit`: absent → 10000, below 1 → no limit (today's request, the
server's off switch). The main app reads it inside the transaction that starts each poll; the notification extension
reads it right before each request.

## Today (HEAD 9f61e6ca9c)

- `submodules/TelegramCore/Sources/State/AccountStateManager.swift`, `startFirstOperation`, case `.pollDifference`
  (:806):
  - :814-816 capture locals; :818-840 the poll's state transaction. It reads `ios_disable_parallel_channel_reset_v2`
    from the app configuration (:821-826) and returns `(state, invalidatedChannels, disableParallelChannelReset)`,
    destructured by the `mapToSignal` at :842.
  - :844-849 `let flags: Int32 = 0`, a Q14 comment saying why the limit is not sent, `let ptsTotalLimit: Int32? = nil`.
  - :857 `network.request(Api.functions.updates.getDifference(flags: flags, …, ptsTotalLimit: ptsTotalLimit, …))`.
  - A `differenceSlice` continues as a new `.pollDifference` operation at the head of the queue (:971), so it runs the
    state transaction again.
- `standalonePollDifference` (:1410, notification extension): the state comes from `postbox.stateView() |> … |> take(1)`
  (:1420-1428), with no transaction; :1431-1436 are the same flags/comment/nil and :1438 the request (`date: Int32.max`).
- `Sources/State/AppConfiguration.swift:3` `currentAppConfiguration(transaction:)` reads `PreferencesKeys.appConfiguration`
  exactly as :822 does. App-configuration numbers are `JSON.number(Double)`, and the subscript hands them out as `Double`
  (`Sources/Utils/JSON.swift`); `JSON(dictionary:)` turns a Swift `Int` into a `Double` too.
- TL (`submodules/TelegramApi/swift_scheme.tl:2856`):
  `updates.getDifference#19c2f763 flags:# pts:int pts_limit:flags.1?int pts_total_limit:flags.0?int date:int qts:int qts_limit:flags.2?int`.
  A set bit with a nil value aborts serialization (`TLAbortMissingField`); a value whose bit is clear is silently not
  sent (`StateSyncApi.swift` header). So flags.0 must be set exactly when the limit is non-nil.
- Tests: `Tests/StateSync/StateSyncApi.swift:195-199` `getDifferencePayload` hardcodes `flags: 0, ptsTotalLimit: nil`;
  `Tests/StateSync/StateSyncTestCase.swift:163-172` `assertGetDifference` compares through it.
  `Tests/StateSync/StateSyncFixture.swift:359` `seedAppConfiguration(_:)` writes the app configuration.

## Design

- **`currentPtsTotalLimit(transaction:)`** (FIXED INTERFACE) in the new file `Sources/State/PtsTotalLimit.swift`, with
  `defaultPtsTotalLimit = 10000`. `as? Double`; not a number or not finite → 10000; `< 1` → nil (0, negatives, and a
  fraction that would truncate to 0); `>= Int32.max` → `Int32.max` (`Int32(Double)` traps out of range); otherwise
  `Int32(value)`, rounded toward zero. No `#if DEBUG` here yet: DBG adds the override, so LIM compiles on its own.
- **Main app: read in the poll's own state transaction** (spec: "read in the same transaction that starts each poll"),
  handed out through a per-poll `Atomic<Int32?>` box declared just before the transaction and read where
  `let ptsTotalLimit: Int32? = nil` is today.
  - The box is a `let` declared inside the `.pollDifference` case, so it is per poll. It is written once on the Postbox
    queue and read after `deliverOn(self.queue)` delivered that transaction's value: the same chain, no race. It is not
    the Swift 6.4 miscompile shape (no mutable local is captured; the closures escape).
  - The names `flags` and `ptsTotalLimit` stay, so the request line :857 is byte-identical.
  - Rejected: a fourth element in the transaction's tuple (:818/:839). It forces a change of the destructure at :842,
    which area A rewrites (RS/RB), so the replacements would not compose. It can be folded in once both have landed.
  - Rejected: a second `postbox.transaction` in front of the request. Besides departing from the spec, it moves the
    request off the block that receives the state transaction's value. Sent from the Postbox queue, it deadlocks
    `PollResultLossCharacterizationTests` (its `answerBeforeCallerContinues` barrier is `Postbox.sharedQueue.sync {}`,
    PollResultLossCharacterizationTests.swift:38); behind a `deliverOn(queue)`, it changes the Q13 interleaving that
    test forces.
- **Extension: a minimal read in front of the request.** The request becomes
  `postbox.transaction { currentPtsTotalLimit } |> castError(MTRpcError.self) |> mapToSignal { network.request(…) }`.
  `retryRequest` re-subscribes it, so a retry reads the value again.
  - Rejected: replacing `stateView() |> take(1)` by a transaction returning `(state, limit)`. Today the extension waits
    for an authorized state; a transaction would complete with no value instead, a behaviour change outside this task.
  - The extension has no `answerBeforeCallerContinues` test, and its request is already sent from the Postbox side.
- **Test helpers:** `getDifferencePayload` and `assertGetDifference` gain `ptsTotalLimit: Int32? = 10000`, the value
  both pollers send with no configuration. Every existing caller keeps its call and now also asserts the limit; nil
  asserts a request without it. The literal 10000 is used rather than the production constant, so a change of the
  default fails tests.
- Rejected: unit tests of the mapping on its own. They would reference the new function and turn the RED into a
  compile error; `testValuesAreNormalised` covers the mapping through the real poll.

## Edits

Production (`--prod`):
1. `AccountStateManager.swift`, anchor: the blank line (16 spaces) + `let signal = postbox.transaction { transaction ->`
   (:817-818, the only occurrence; the anchor stops before the tuple type and includes no local above it): declares
   `let ptsTotalLimitBox = Atomic<Int32?>(value: nil)` with a two-line comment, between the captured locals and the
   transaction.
2. `AccountStateManager.swift`, anchor the `if let appConfig = … ios_disable_parallel_channel_reset_v2 … }` block
   (:822-826): appends a blank line and `let _ = ptsTotalLimitBox.swap(currentPtsTotalLimit(transaction: transaction))`.
3. `AccountStateManager.swift`, anchor :844-849 (24-space indent: flags, Q14 comment, nil): replaced by a new comment,
   `let ptsTotalLimit: Int32? = ptsTotalLimitBox.with { $0 }` and
   `let flags: Int32 = ptsTotalLimit != nil ? (1 << 0) : 0`. :857 is unchanged.
4. `AccountStateManager.swift`, anchor :1431-1438 (20-space indent: flags, Q14 comment, nil, blank, request): replaced by
   a comment and the transaction → `castError` → `mapToSignal` request. The following `|> map(Optional.init)`,
   `catch` and `retryRequest` lines are unchanged.
5. New file `submodules/TelegramCore/Sources/State/PtsTotalLimit.swift` (`defaultPtsTotalLimit`,
   `currentPtsTotalLimit`). Sources are globbed; no BUILD edit.

Tests (`--tests`):
6. `StateSyncApi.swift`, `getDifferencePayload` (doc comment + function): new `ptsTotalLimit: Int32? = 10000` parameter
   that also sets flags.0; doc comment updated.
7. `StateSyncTestCase.swift`, `assertGetDifference` (doc comment + function): same parameter, forwarded.
8. New file `submodules/TelegramCore/Tests/StateSync/PtsTotalLimitTests.swift` (globbed; no BUILD edit).

Production code, as applied:
`submodules/TelegramCore/Sources/State/AccountStateManager.swift` — replaces:

```swift

                
                let signal = postbox.transaction { transaction ->
```

with:

```swift

                
                // The pts_total_limit this poll sends (audit Q14). The state transaction below reads it beside the
                // other app-configuration switches, and the getDifference request it starts sends it.
                let ptsTotalLimitBox = Atomic<Int32?>(value: nil)
                
                let signal = postbox.transaction { transaction ->
```

`submodules/TelegramCore/Sources/State/AccountStateManager.swift` — replaces:

```swift
                    if let appConfig = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self), let data = appConfig.data {
                        if let _ = data["ios_disable_parallel_channel_reset_v2"] {
                            disableParallelChannelReset = true
                        }
                    }
```

with:

```swift
                    if let appConfig = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self), let data = appConfig.data {
                        if let _ = data["ios_disable_parallel_channel_reset_v2"] {
                            disableParallelChannelReset = true
                        }
                    }
                    
                    let _ = ptsTotalLimitBox.swap(currentPtsTotalLimit(transaction: transaction))
```

`submodules/TelegramCore/Sources/State/AccountStateManager.swift` — replaces:

```swift
                        let flags: Int32 = 0
                        // pts_total_limit is intentionally not sent: a differenceTooLong reset leaves non-channel messages
                        // unrevalidated (stale edits, deleted messages kept), so do not enable it before regular chats can be
                        // revalidated after a reset (audit Q14). The server still answers differenceTooLong on its own for
                        // very large gaps.
                        let ptsTotalLimit: Int32? = nil
```

with:

```swift
                        // pts_total_limit (audit Q14) goes with every getDifference, slices included: a gap larger than the
                        // limit answers differenceTooLong on the first call. flags.0 marks it present; a set bit with no value
                        // cannot be serialized, and a value without the bit is not sent.
                        let ptsTotalLimit: Int32? = ptsTotalLimitBox.with { $0 }
                        let flags: Int32 = ptsTotalLimit != nil ? (1 << 0) : 0
```

`submodules/TelegramCore/Sources/State/AccountStateManager.swift` — replaces:

```swift
                    let flags: Int32 = 0
                    // pts_total_limit is intentionally not sent: a differenceTooLong reset leaves non-channel messages
                    // unrevalidated (stale edits, deleted messages kept), so do not enable it before regular chats can be
                    // revalidated after a reset (audit Q14). The server still answers differenceTooLong on its own for
                    // very large gaps.
                    let ptsTotalLimit: Int32? = nil
                    
                    let request = network.request(Api.functions.updates.getDifference(flags: flags, pts: authorizedState.pts, ptsLimit: nil, ptsTotalLimit: ptsTotalLimit, date: Int32.max, qts: authorizedState.qts, qtsLimit: nil))
```

with:

```swift
                    // pts_total_limit (audit Q14): the value the app sends, read before each request. A gap larger than the
                    // limit answers differenceTooLong, which the extension leaves to the app (Q3).
                    let request = postbox.transaction { transaction -> Int32? in
                        return currentPtsTotalLimit(transaction: transaction)
                    }
                    |> castError(MTRpcError.self)
                    |> mapToSignal { ptsTotalLimit -> Signal<Api.updates.Difference, MTRpcError> in
                        let flags: Int32 = ptsTotalLimit != nil ? (1 << 0) : 0
                        return network.request(Api.functions.updates.getDifference(flags: flags, pts: authorizedState.pts, ptsLimit: nil, ptsTotalLimit: ptsTotalLimit, date: Int32.max, qts: authorizedState.qts, qtsLimit: nil))
                    }
```

New file `submodules/TelegramCore/Sources/State/PtsTotalLimit.swift`:

```swift
import Foundation
import Postbox

/// The `pts_total_limit` sent with `updates.getDifference` when the app configuration has no `pts_total_limit`
/// (audit Q14).
let defaultPtsTotalLimit: Int32 = 10000

/// The `pts_total_limit` to send with `updates.getDifference`, nil for none (flags.0 clear).
///
/// It comes from the app-configuration key `pts_total_limit`, which arrives as a number (Double):
/// - absent, or not a number: `defaultPtsTotalLimit`;
/// - below 1: nil. A request without the limit is the server's off switch;
/// - otherwise the value, rounded toward zero and capped at `Int32.max`.
///
/// A gap larger than the limit answers `updates.differenceTooLong`. The main app reads this in the transaction
/// that starts each poll, so every request of a chain carries it, slices included; the notification extension
/// reads it before each request and leaves the reset to the app (Q3).
func currentPtsTotalLimit(transaction: Transaction) -> Int32? {
    let appConfiguration = currentAppConfiguration(transaction: transaction)
    guard let data = appConfiguration.data, let value = data["pts_total_limit"] as? Double, value.isFinite else {
        return defaultPtsTotalLimit
    }
    if value < 1.0 {
        return nil
    }
    if value >= Double(Int32.max) {
        return Int32.max
    }
    return Int32(value)
}
```

## Tests

Changed helpers (`--tests`):

`submodules/TelegramCore/Tests/StateSync/StateSyncApi.swift` — becomes:

```swift
    /// The exact bytes `Network` hands the engine for `updates.getDifference` with these arguments
    /// (compare with `ScriptedRequest.payload`). The main app and the extension send `pts_total_limit`
    /// (flags.0) on every request: 10000 when the app configuration has no `pts_total_limit` (audit Q14).
    /// nil is a request without it (flags 0). `pts_limit` and `qts_limit` are never sent.
    static func getDifferencePayload(pts: Int32, date: Int32, qts: Int32, ptsTotalLimit: Int32? = 10000) -> Data {
        let flags: Int32 = ptsTotalLimit != nil ? (1 << 0) : 0
        return Api.functions.updates.getDifference(flags: flags, pts: pts, ptsLimit: nil, ptsTotalLimit: ptsTotalLimit, date: date, qts: qts, qtsLimit: nil).1.makeData()
    }
```

`submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift` — becomes:

```swift
    /// Asserts that request `index` is `updates.getDifference` with exactly these arguments. `ptsTotalLimit`
    /// defaults to what both pollers send when the app configuration has no `pts_total_limit` (10000); nil
    /// asserts a request without the limit.
    func assertGetDifference(_ index: Int, pts: Int32, date: Int32, qts: Int32, ptsTotalLimit: Int32? = 10000, file: StaticString = #filePath, line: UInt = #line) {
        let requests = self.server.requests
        guard index < requests.count else {
            XCTFail("no request \(index); log: \(requests.map { $0.name })", file: file, line: line)
            return
        }
        XCTAssertEqual(requests[index].name, Name.getDifference, file: file, line: line)
        XCTAssertEqual(requests[index].payload, StateSyncApi.getDifferencePayload(pts: pts, date: date, qts: qts, ptsTotalLimit: ptsTotalLimit), "arguments: \(requests[index].arguments)", file: file, line: line)
    }
```

New file `submodules/TelegramCore/Tests/StateSync/PtsTotalLimitTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// `pts_total_limit` on the main app's `updates.getDifference` (audit Q14; spec
/// `docs/superpowers/specs/2026-10-15-difference-too-long-design.md`, section 5). The value is the app-configuration
/// key `pts_total_limit`, read in the transaction that starts each poll (`currentPtsTotalLimit`): 10000 when the key
/// is absent, no limit (flags.0 clear) below 1, and it goes with every request of a chain, slices included.
final class PtsTotalLimitTests: StateSyncTestCase {
    /// With no `pts_total_limit` in the app configuration the request carries 10000 (flags.0 set).
    func testAbsentKeySendsTheDefaultLimit() {
        self.launchIdle()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: 10000)
    }

    /// The configured value is sent as it is.
    func testConfiguredValueIsSent() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.launchIdle()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: 500)
    }

    /// Zero is the server's off switch: the request is the one sent before the limit existed, flags 0 and no limit.
    func testZeroSendsNoLimit() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 0])
        self.launchIdle()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: nil)
    }

    /// Every request of a slice chain carries the limit: the continuation is a poll of its own and reads the value
    /// in its own state transaction.
    func testEverySliceCarriesTheLimit() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 200, qts: 5, date: self.baseDate + 20, seq: 10)
        )))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: 500)
        self.assertGetDifference(1, pts: 150, date: self.baseDate + 10, qts: 5, ptsTotalLimit: 500)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 200, qts: 5, date: self.baseDate + 20, seq: 10))
    }

    /// Each poll reads the value again, so a changed app configuration applies from the next poll on.
    func testEachPollReadsTheCurrentValue() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.launchIdle()

        self.fixture.seedAppConfiguration(["pts_total_limit": 700])
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: 500)
        self.assertGetDifference(1, pts: 100, date: self.baseDate + 1, qts: 5, ptsTotalLimit: 700)
    }

    /// App-configuration numbers arrive as Double. A fraction is rounded toward zero, anything below 1 sends no limit,
    /// a value above Int32.max is capped, and a value that is not a number counts as absent (10000). One poll per
    /// value, each started by `reset()`.
    func testValuesAreNormalised() {
        self.launchIdle()

        let cases: [(value: Any, expected: Int32?)] = [
            (250.9, 250),
            (0.5, nil),
            (-5, nil),
            (1e12, Int32.max),
            ("100", 10000)
        ]
        for (offset, item) in cases.enumerated() {
            let index = offset + 1
            self.fixture.seedAppConfiguration(["pts_total_limit": item.value])
            self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
            self.fixture.resetStateManager()
            XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: index + 1))
            self.drainOperationQueue()
            self.assertGetDifference(index, pts: 100, date: self.baseDate + 1, qts: 5, ptsTotalLimit: item.expected)
        }
        XCTAssertEqual(self.server.requestNames.count, cases.count + 1)
    }
}

/// The notification extension's `standalonePollDifference` sends the same `pts_total_limit` as the app, read
/// before each request. On a larger gap the server answers differenceTooLong, which the extension leaves to the
/// app (Q3, pinned in NotificationExtensionPollCharacterizationTests).
final class PtsTotalLimitNotificationExtensionTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    /// With no `pts_total_limit` in the app configuration the extension sends 10000.
    func testAbsentKeySendsTheDefaultLimit() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5, ptsTotalLimit: 10000)
    }

    /// The configured value goes with every call, the one after a slice included.
    func testConfiguredValueIsSentOnEveryCall() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            intermediateState: StateSyncApi.state(pts: 150, qts: 6, date: self.baseDate + 10, seq: 11)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 200, qts: 7, date: self.baseDate + 20, seq: 12)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), false)
        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5, ptsTotalLimit: 500)
        self.assertGetDifference(1, pts: 150, date: Int32.max, qts: 6, ptsTotalLimit: 500)
    }

    /// Zero sends no limit, as in the app.
    func testZeroSendsNoLimit() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 0])
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5, ptsTotalLimit: nil)
    }
}
```

### Expected RED (after `--tests`, before `--prod`)

The target compiles (the new tests use only existing harness API). Every request still goes out with flags 0 and no
limit: 20 bytes on the wire against the 24 the tests now expect.

- **Every test that calls `assertGetDifference`** fails on its payload line with
  `XCTAssertEqual failed: ("20 bytes") is not equal to ("24 bytes") - arguments: updates.getDifference(flags: 0, pts: …`.
  At 9f61e6ca9c those are 11 tests:
  - DifferenceCharacterizationTests: testLaunchWithEmptyDifference, testSliceChainContinuesFromIntermediateState,
    testNoInnerStateBootstrapsWithGetState, testDifferenceTooLongAfterASliceDeliversTheSliceEvents,
    testSliceContinuationRunsBeforeGroupsPushedMidPoll, testAddUpdatesBeforeResetIsDropped;
  - NotificationExtensionPollCharacterizationTests: testStandalonePollSendsMaxDateAndKeepsStoredDate,
    testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp;
  - PushCharacterizationTests: testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait, testResetInBatchCommitsAndDeliversEvents;
  - PollResultLossCharacterizationTests: testDifferenceAnsweredBeforeThePollContinuesIsDelivered.

  Tests that earlier tasks of this plan (RS, RB, RC, RG, LF, F*) added or changed fail the same way when they call
  `assertGetDifference`. None of them needs an edit: `--prod` turns them green. In plan order (CONF, RS, RB, RC, RG,
  LF, F1-F3 applied first) those are 5 more, all in DifferenceCharacterizationTests (checked by the cross-area
  checker, see research-notes.md):
  - RS: testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts, testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage;
  - RB: testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset, testTwoDifferenceTooLongInARowResetTwiceThenFinish,
    testConsecutiveResetCountStartsOverAfterAPollWithoutReset.

  (testDifferenceTooLongAfterASliceDeliversTheSliceEvents and PollResultLoss's test are already in the list above, with
  RS's bodies.) No RC, RG, LF, CONF or F* test calls the helpers, so none of those goes RED here. In total 16 existing
  tests fail on the payload line before `--prod`.
- New, failing the same way: PtsTotalLimitTests.testAbsentKeySendsTheDefaultLimit, testConfiguredValueIsSent,
  testEverySliceCarriesTheLimit, testEachPollReadsTheCurrentValue, testValuesAreNormalised (its 250.9, 1e12 and "100"
  cases; 0.5 and -5 pass); PtsTotalLimitNotificationExtensionTests.testAbsentKeySendsTheDefaultLimit,
  testConfiguredValueIsSentOnEveryCall.
- New, passing already (they pin the no-limit request that must survive): PtsTotalLimitTests.testZeroSendsNoLimit,
  PtsTotalLimitNotificationExtensionTests.testZeroSendsNoLimit.

After `--prod` the whole suite is green.

## Expected count

+9 tests (PtsTotalLimitTests 6, PtsTotalLimitNotificationExtensionTests 3). No test is removed. Executed 412 → 421
in plan order.

## Risks

- The default 10000 is live from this commit: an account more than 10000 pts behind gets `differenceTooLong` on its next
  poll. That is the design, and the reset fixes (RS..RG, LF, F*) come earlier in the plan order; do not land LIM ahead of
  them.
- Reviewer: the box is declared inside the `.pollDifference` case (one per poll), written only inside the state
  transaction, read only after that transaction delivered; the request line :857 is unchanged.
- Reviewer: flags.0 is set exactly when the limit is non-nil, in both pollers (a mismatch aborts the process or drops
  the value silently).
- Composition: area A's LOG (later) must not anchor on the extension's old request line (rewritten here) or the old
  :844-849 lines; anchors on :857, on `|> retryRequest`/`return request` and on the transaction tuple at :818/:839/:842 are
  untouched by this task. If a task before LIM edited `getDifferencePayload` or `assertGetDifference`, item 6/7 would
  not apply; `apply_task.py --check` says so.
- Any test that compares `updates.getDifference` bytes without the helpers (none at 9f61e6ca9c) needs the limit.
- No client-side floor (spec section 6): a configured 1 makes every poll a reset; 0 switches the limit off.

## Commit message

```
TelegramCore: send pts_total_limit from app config on every getDifference (Q14)

Both pollers send the app-config value pts_total_limit with every updates.getDifference,
slices included: 10000 when the key is absent, no limit below 1. The main app reads it in
the transaction that starts each poll, the notification extension before each request.
The getDifference test helpers assert the limit, 10000 by default.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
