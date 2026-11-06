# A1: a history fill's request retries transient errors until it succeeds; a definite 4xx closes nothing

Area A (history fill and Postbox). Plan order: area D, then **A1**, A2, A3, A4, then area B, then area C.
Owner decision **D4** (2026-10-15); audit **Q15**; follow-up "Fill request gives up"
(`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, differenceTooLong section).
Apply: `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> A1 --tests`,
run `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (RED below), then
`... A1 --prod`, run it again (GREEN).

## Goal

`fetchMessageHistoryHole`'s own request (getHistory, getReplies, search, getSavedHistory, ...) today gives up on
its first error and closes nothing. From this task on, a transient error (a 5xx, a flood wait) is retried until
the request succeeds, with a growing delay, and never given up (owner rule: nothing in the state update path
gives up); a definite answer (a 4xx such as PEER_ID_INVALID or CHANNEL_PRIVATE) still closes nothing, is not
retried, and is now logged.

## Today (HEAD 2ffe3d39aa)

- `submodules/TelegramCore/Sources/State/Holes.swift:966-985`: the request goes through
  `retry(retryOnError: { CHANNEL_PRIVATE on a thread -> false, else true }, delayIncrement: 0.1, maxDelay: 2.0,
  maxRetries: 0, ...)` and then `catch { _ in .single(nil) }`. With `maxRetries: 0`, `Signal_Catch.swift:160-165`
  counts the first error as retry 1 and `count >= maxRetries` puts the error at once: **nothing is ever retried**.
  The CHANNEL_PRIVATE-for-threads branch only decides whether the same error arrives through `putError`
  directly or through the max-retries check; either way the result is `nil` and the fill closes nothing
  (`:986-989`).
- In production the engine already re-sends some errors on its own before the request signal sees them: with the
  defaults `automaticFloodWait: true` and `failOnServerErrors: false` (`Network.swift:1480-1493`), MtProtoKit
  restarts a `500`/`-500` after 2 s and waits out a `FLOOD_WAIT_n` (`MTRequestMessageService.m:890-975`). So the
  fill rarely sees them, but it does see other 5xx codes, client-side `500 TL_VERIFICATION_ERROR`
  (`Network.swift:1408`), `500 ENGINE_SWITCHED` (`NetworkEngine.swift:298`), and whatever another engine hands back.
- The harness's `ScriptedServer` hands `.error(code:text:)` to the caller as an engine does once its own policy
  stopped waiting (`ScriptedServer.swift:16-19`), so a scripted 500 reaches the fill's retry directly.
- The fill's confirmation (`confirmStoredMessages`, `StoredMessageConfirmation.swift:222-253`) already retries
  every error (`retryRequest`, 0.2 s / 5 s) except CHANNEL_PRIVATE / CHANNEL_INVALID on `channels.getMessages`,
  which it logs and treats as no verdict.

## Design

- **Classification** (`historyFillRequestErrorIsDefinite`, new file `HistoryFillRequestRetry.swift`):
  1. text starts with `FLOOD_` (`FLOOD_WAIT_n`, `FLOOD_PREMIUM_WAIT_n`): transient, under any code;
  2. text is `CHANNEL_PRIVATE`: definite, under any code;
  3. code in `400...499`: definite (this includes `420 FROZEN_METHOD_INVALID`, which is not a flood wait and
     would otherwise retry forever on a frozen account, and the logout-type 401/406, which the session itself
     handles; logout-type situations are the owner's one allowed exception to "never give up");
  4. everything else (5xx, `-500`, code 0, unknown codes): transient.

  **Revised in the G-A fix round (2026-10-16, research-notes Revision 8):** a text that starts with `TL_`
  (`TL_VERIFICATION_ERROR`, `TL_PARSING_ERROR`, any other) is checked first and is definite under any code: this
  build cannot read the answer, so retrying cannot fix it.
- **CHANNEL_PRIVATE-for-threads is kept, and is now simply part of the rule.** The old `retryOnError` branch was
  effectively dead (see Today: nothing was retried anyway). Under D4 CHANNEL_PRIVATE is definite for every fill,
  thread or not, which is exactly the behaviour every fill had before (no retry, nil). Do not re-add a
  thread-specific branch.
- **Retry**: `retry(retryOnError: !definite, delayIncrement: 0.2, maxDelay: 5.0, maxRetries: nil, onQueue:
  .concurrentDefaultQueue())`, the values `retryRequest` and the fill's confirmation use. The delay is not
  derived from `FLOOD_WAIT_n`: with `automaticFloodWait` the engine waits those out itself, and a flood wait
  that reaches the fill is retried at most every 5 s like any other transient error.
- **Logging**: the first transient failure and the 11th (`historyFillRequestFailureLogThreshold = 10`, as in the
  confirmation) are logged with code and text, so a request that never succeeds can be told from a slow one; a
  definite answer is logged once ("a definite answer; closing nothing"). The fill's description is a closure,
  evaluated only when a line is logged (`Logger.log` takes an autoclosure).
- **Shape**: the whole chain is one generic helper, `historyFillRequestRetryingTransientErrors(_:describe:) ->
  Signal<T?, NoError>`; Holes.swift calls it in place of the old `retry |> map |> catch` lines, so the rest of the
  fill (`mapToSignal { result in guard let result ... }`) is unchanged. A fill disposed while retrying stops (the
  `retry` operator's disposable); the hole manager disposes its pending fills only when it goes (its `deinit`,
  since the G-A fix round).
- Rejected: `retryRequest` (it retries 4xx too, and the owner decided a definite answer closes nothing);
  honouring the `FLOOD_WAIT_n` seconds (the engine already does); a thread-only CHANNEL_PRIVATE branch (dead).
- Consequence to know: a fill that keeps hitting a transient error now stays pending (its view keeps loading;
  `ManagedMessageHistoryHoles` keeps the entry) instead of closing nothing at once. That is D4.

## Edits

1. **New file** `submodules/TelegramCore/Sources/State/HistoryFillRequestRetry.swift` (full code below):
   `historyFillRequestErrorIsDefinite`, `historyFillRequestRetryingTransientErrors`, three private constants.
2. `submodules/TelegramCore/Sources/State/Holes.swift`, one replacement. Old: `:966-985`, from
   `            return request` through the `catch { _ -> Signal<Api.messages.Messages?, NoError> in return .single(nil) }`
   block. New: a 3-line comment and
   `return historyFillRequestRetryingTransientErrors(request, describe: { return "fetch for \(peerInput) direction \(direction) space \(space)" })`.
   The following `|> mapToSignal { result -> ... in` line is untouched.

### New file `HistoryFillRequestRetry.swift`

```swift
import Foundation
import SwiftSignalKit
import MtProtoKit

/// A history fill re-sends its request after a transient error 0.2 s later than the time before, at most
/// 5 s apart: the values of `retryRequest` and of the fill's own confirmation (`confirmStoredMessages`).
private let historyFillRequestRetryDelayIncrement: Double = 0.2
private let historyFillRequestRetryMaxDelay: Double = 5.0

/// A fill request that keeps failing with transient errors is logged on its first failure and once more
/// past this many, so one that never succeeds can be told from a slow one. It is still retried.
private let historyFillRequestFailureLogThreshold = 10

/// Whether `error`, the answer to a history fill's own request, is the server's definite answer (owner
/// decision D4, 2026-10-15; audit Q15). A definite answer closes nothing and is not retried:
/// - `CHANNEL_PRIVATE`, under any code: the account can no longer read the chat. `confirmStoredMessages`
///   treats it the same way. Before D4 only a thread fill held it back from its retry, and that retry never
///   ran anyway (`maxRetries: 0`), so no fill retries it now and none did before.
/// - every other 4xx except a flood wait: `PEER_ID_INVALID`, `CHANNEL_INVALID`, `MSG_ID_INVALID`, the 420
///   `FROZEN_METHOD_INVALID`, and the logout-type 401/406 answers, which the session handles itself.
///
/// Everything else is transient and is retried until the request succeeds: a 5xx (`-500`,
/// `TL_VERIFICATION_ERROR` and `ENGINE_SWITCHED` included), a flood wait (`FLOOD_WAIT_*`,
/// `FLOOD_PREMIUM_WAIT_*`, under any code; with `automaticFloodWait` the engine normally waits those out
/// itself and never hands them back), and any code outside 400...499.
func historyFillRequestErrorIsDefinite(_ error: MTRpcError) -> Bool {
    let text = error.errorDescription ?? ""
    if text.hasPrefix("FLOOD_") {
        return false
    }
    if text == "CHANNEL_PRIVATE" {
        return true
    }
    return error.errorCode >= 400 && error.errorCode < 500
}

/// `request`, a history fill's own request, as the fill sends it (owner decision D4, 2026-10-15): a
/// transient error is retried until the request succeeds, 0.2 s later each time and at most 5 s apart, and
/// is never given up; its first failure and the one past `historyFillRequestFailureLogThreshold` are
/// logged. A definite answer (`historyFillRequestErrorIsDefinite`) is logged and becomes nil, which closes
/// nothing. `describe` names the fill in the log and runs only when a line is logged.
func historyFillRequestRetryingTransientErrors<T>(_ request: Signal<T, MTRpcError>, describe: @escaping () -> String) -> Signal<T?, NoError> {
    let failureCount = Atomic<Int>(value: 0)
    return request
    |> `catch` { error -> Signal<T, MTRpcError> in
        let count = failureCount.modify { $0 + 1 }
        if !historyFillRequestErrorIsDefinite(error) && (count == 1 || count == historyFillRequestFailureLogThreshold + 1) {
            Logger.shared.log("fetchMessageHistoryHole", "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), failure \(count); retrying")
        }
        return .fail(error)
    }
    |> retry(retryOnError: { error in
        return !historyFillRequestErrorIsDefinite(error)
    }, delayIncrement: historyFillRequestRetryDelayIncrement, maxDelay: historyFillRequestRetryMaxDelay, maxRetries: nil, onQueue: .concurrentDefaultQueue())
    |> map { value -> T? in
        return value
    }
    |> `catch` { error -> Signal<T?, NoError> in
        Logger.shared.log("fetchMessageHistoryHole", "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), a definite answer; closing nothing")
        return .single(nil)
    }
}
```

### `Holes.swift` replacement (new text)

```swift
            // A transient error (a 5xx, a flood wait the engine handed back) is retried until the request
            // succeeds, with a growing delay, and never given up; a definite answer (a 4xx, CHANNEL_PRIVATE)
            // closes nothing and is logged (HistoryFillRequestRetry.swift, owner decision D4, audit Q15).
            return historyFillRequestRetryingTransientErrors(request, describe: {
                return "fetch for \(peerInput) direction \(direction) space \(space)"
            })
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/HistoryFillRequestErrorTests.swift` (BUILD globs it). It uses
the fill helpers of `HistoryFillReconciliationTests.swift` (`addHistoryFillHole`, `historyFill`,
`runHistoryFill`, `downwardFillDirection`).

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import MtProtoKit
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getReplies = "messages.getReplies"

/// A history fill's own request and its errors (owner decision D4, 2026-10-15; audit Q15). A transient
/// error (a 5xx, a flood wait) is retried until the request succeeds, with a growing delay, and never given
/// up; a definite answer (a 4xx, CHANNEL_PRIVATE) closes nothing and is not retried. Before D4 the request
/// had `maxRetries: 0`, so its first error, whatever it was, ended the fill with nothing closed. The fills
/// are driven directly, as ManagedMessageHistoryHoles starts them; no state manager runs.
final class HistoryFillRequestErrorTests: StateSyncTestCase {
    /// Two internal server errors, then the answer: the fill re-sends getHistory until it succeeds and then
    /// closes its hole exactly as a first-time answer would have.
    func testServerErrorIsRetriedUntilTheFillSucceeds() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(getHistory, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getHistory, getHistory], "the fill gave up on a transient error")
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// A flood wait the engine hands back (with `automaticFloodWait` it normally waits one out itself) is
    /// transient too: retried until the request succeeds.
    func testFloodWaitIsRetriedUntilTheFillSucceeds() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .error(code: 420, text: "FLOOD_WAIT_3"))
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getHistory], "the fill gave up on a flood wait")
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// Pin: a definite answer ends the fill at once with nil. Nothing is retried, stored or closed (the
    /// fill completing at all shows that no retry is pending).
    func testDefiniteErrorClosesNothingAndIsNotRetried() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .error(code: 400, text: "PEER_ID_INVALID"))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertNil(result)
        XCTAssertEqual(self.server.requestNames, [getHistory])
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... Int(Int32.max - 1)))
    }

    /// Pin, the behaviour the owner kept: a thread fill (messages.getReplies) answered CHANNEL_PRIVATE is not
    /// retried and closes nothing.
    func testChannelPrivateOnAThreadFillIsNotRetried() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channelId = self.seedChannel(310, pts: 20, storedMessageId: nil)
        self.server.on(getReplies, .error(code: 400, text: "CHANNEL_PRIVATE"))

        let result = self.runHistoryFill(peerInput: .direct(peerId: channelId, threadId: 5), direction: self.downwardFillDirection(channelId))

        XCTAssertNil(result)
        XCTAssertEqual(self.server.requestNames, [getReplies])
    }

    /// The classification behind the retry: a 4xx is definite except a flood wait, CHANNEL_PRIVATE is
    /// definite under any code, everything else is transient.
    func testErrorClassification() {
        func isDefinite(_ code: Int32, _ text: String) -> Bool {
            return historyFillRequestErrorIsDefinite(MTRpcError(errorCode: code, errorDescription: text))
        }
        XCTAssertTrue(isDefinite(400, "PEER_ID_INVALID"))
        XCTAssertTrue(isDefinite(400, "CHANNEL_INVALID"))
        XCTAssertTrue(isDefinite(400, "MSG_ID_INVALID"))
        XCTAssertTrue(isDefinite(400, "CHANNEL_PRIVATE"))
        XCTAssertTrue(isDefinite(406, "CHANNEL_PRIVATE"))
        XCTAssertTrue(isDefinite(500, "CHANNEL_PRIVATE"), "CHANNEL_PRIVATE is definite under any code")
        XCTAssertTrue(isDefinite(420, "FROZEN_METHOD_INVALID"), "a 420 that is not a flood wait is definite")
        XCTAssertTrue(isDefinite(401, "AUTH_KEY_UNREGISTERED"))
        XCTAssertTrue(isDefinite(406, "AUTH_KEY_DUPLICATED"))
        XCTAssertFalse(isDefinite(500, "INTERNAL_SERVER_ERROR"))
        XCTAssertFalse(isDefinite(-500, "INTERNAL_SERVER_ERROR"))
        XCTAssertFalse(isDefinite(500, "TL_VERIFICATION_ERROR"))
        XCTAssertFalse(isDefinite(500, "ENGINE_SWITCHED"))
        XCTAssertFalse(isDefinite(503, "TIMEOUT"))
        XCTAssertFalse(isDefinite(420, "FLOOD_WAIT_3"))
        XCTAssertFalse(isDefinite(420, "FLOOD_PREMIUM_WAIT_3"))
        XCTAssertFalse(isDefinite(400, "FLOOD_WAIT_3"), "a flood wait is transient under any code")
        XCTAssertFalse(isDefinite(0, ""), "a code outside 400...499 is transient")
    }
}
```

### Expected RED (tests applied, production not yet)

**Compile-RED**: `testErrorClassification` calls `historyFillRequestErrorIsDefinite`, which does not exist yet,
so `TelegramCoreTestsLib` does not build: `cannot find 'historyFillRequestErrorIsDefinite' in scope`
(HistoryFillRequestErrorTests.swift). That is the expected RED. For reference, with that one test commented out
the behavioural RED would be:

| Test | Before A1 `--prod` |
|---|---|
| `testServerErrorIsRetriedUntilTheFillSucceeds` | fails: `requestNames` is `["messages.getHistory"]` ("the fill gave up on a transient error"); `removedIndices` nil; 10 not stored; holes `1...2147483646`, not `1...9` |
| `testFloodWaitIsRetriedUntilTheFillSucceeds` | fails the same way ("the fill gave up on a flood wait") |
| `testDefiniteErrorClosesNothingAndIsNotRetried` | passes (pin; must stay green) |
| `testChannelPrivateOnAThreadFillIsNotRetried` | passes (pin of the behaviour the owner kept) |
| `testErrorClassification` | does not compile (above) |

After `--prod` all five pass, and every existing test stays green: no existing test scripts an error for a
fill's own request (`grep -n "\.error(code" submodules/TelegramCore/Tests/StateSync/*.swift`: only getDifference,
help.test and the confirmation's getMessages/channels.getMessages).

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 446 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+5 tests (`HistoryFillRequestErrorTests`) in `//submodules/TelegramCore:TelegramCoreTests` (441 executed at HEAD
2ffe3d39aa, before area D).

## Risks

- **A transient error that never clears keeps the fill (and its view's loading state) pending**, retried at most
  every 5 s, for the session (the hole manager never drops a pending fill; it is disposed only at teardown), for
  example a deterministic 5xx for one chat. Meanwhile it holds its chat/thread/space key, so no other fill of that
  key starts. That is the owner's rule; the 11th failure is logged so it can be found in a log. A client-side
  failure to read the answer (`TL_VERIFICATION_ERROR`, `TL_PARSING_ERROR`) is definite since the G-A fix round,
  so it closes nothing instead of retrying forever.
- `errorDescription` is an implicitly unwrapped `String!` in Swift (`MTRpcError.h` has no nullability
  annotation); the helper reads it with `?? ""` exactly as `StoredMessageConfirmation.swift:53,250` does.
- `.download` fills (`ChatHistoryPreloadManager`) take the same path; their worker sessions never answer in the
  harness, so that path has no test. Read the call: there is no branch on the source.
- `testChannelPrivateOnAThreadFillIsNotRetried` fills `.direct(channel, threadId: 5)` of a broadcast channel,
  which makes `messages.getReplies` (`requestThreadId`, Holes.swift:383-397). If the request shape for threads
  changes, the scripted name must follow.
- Swift 6.4 shape: no closure here has a weak/unowned capture list.

## Commit message

```
TelegramCore: history fill requests retry transient errors until they succeed

fetchMessageHistoryHole's request had maxRetries: 0, so its first error of
any kind ended the fill with nothing closed (audit Q15). A transient error
(a 5xx, a flood wait the engine hands back) is now retried with a growing
delay (0.2 s more each time, at most 5 s) until the request succeeds; a
definite answer (a 4xx, CHANNEL_PRIVATE under any code) still closes nothing
and is now logged. The old CHANNEL_PRIVATE-for-threads branch is subsumed:
no fill retries CHANNEL_PRIVATE, as before.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
