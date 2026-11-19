# Task D1: `DifferencePolicy` and `fetchAndApplyDifference(policy:)`, one getDifference attempt for the app and the extension

Spec: section 3 point 3 (`docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`). Drafted against
`c8f03248d4`. Line numbers below are `c8f03248d4`'s. Every anchor is `c8f03248d4` text that Q1, E1 and E2 leave
unchanged.

D1's edits apply unchanged, and were checked, on three trees:
- `c8f03248d4` alone;
- `c8f03248d4` + Q1 + E1 + E2, as drafted in this directory when D1 was verified (`tasks-Q.json`, `move_E1.py`,
  `move_E2.py`, `tasks-E.json`). See "Assumed earlier edits";
- `0ec844e197`. The stage-3 fix round landed while this was drafted (`04203ee397`, `0ec844e197`). Up to there it
  only reworded a comment in `handleResult`, outside every anchor, and `DifferenceOutcome.swift`'s doc, which D1 does
  not edit. Later fix-round work, seen but not re-checked (`99876ca281` and uncommitted changes), touched only
  `SyncChannelRecovery.swift` and test files.

## Goal

The main app's poll (the `pollDifference` operation in `startFirstOperation`) and the notification extension's
`standalonePollDifference` each build their own copy of one getDifference attempt: read the stored state, request
the difference, turn the answer into a `DifferenceOutcome`. D1 makes that one function,
`Impl.fetchAndApplyDifference(policy:)`, and names what differs between the two in `enum DifferencePolicy`
(`.mainApp`, `.notificationExtension`), in a new `Sync/DifferencePolicy.swift`. The answer's handling, which
the two copies duplicate almost line for line, becomes one free function, `applyDifferenceAnswer`. Nothing about what
either side does changes, including its Signal shape.

## Today (`c8f03248d4`)

`submodules/TelegramCore/Sources/State/AccountStateManager.swift`:

- `:828` `let currentValidityMarker = self.currentValidityMarker`, in `startFirstOperation`'s prologue before
  `switch operation.content`. Only the pollDifference case reads it (`:859`).
- `:830-1051` the pollDifference case:
  - `:831-832` timer invalidated, `currentIsUpdatingValue = true`;
  - `:833-838` locals `queue`, `postbox`, `network`, `mediaBox`, `accountPeerId`, `replayer`;
  - `:840-842` `ptsTotalLimitBox`;
  - `:844-968` `let signal = …`:
    - the state transaction (`:844-867`: state, `ios_disable_parallel_channel_reset_v2`, `currentPtsTotalLimit`
      into the box, invalidated channels whose validity marker is another run's), then `|> deliverOn(self.queue)`
      (`:869`) and `mapToSignal { [weak self] … }` (`:870`);
    - with an inner state:
      - `:875-876` the limit and its flags;
      - `:878-886` `differenceChainLog` creation / `noteRequest`, and `addAsyncResetChannels(peers: invalidatedChannels)`;
      - `:888` `requestStartTime`;
      - `:890-899` the request: `network.request(getDifference(…, date: authorizedState.date, …))`, then
        `map(Optional.init)`, AUTH_KEY_DUPLICATED caught as nil, `retryRequest`;
      - `:901-950` the answer: nil → `.authKeyDuplicated`; `logDifferenceAnswer` (`:906`); differenceTooLong →
        `.tooLong`; otherwise `initialStateWithDifference`, a stored-state check (`.stateChangedMeanwhile`, log
        `:921`), `finalStateWithDifference(asyncResetChannels: disable ? nil : { queue.async { self?.addAsyncResetChannels } })`
        `|> deliverOn(queue)`, pre-cached resources stored, then the replay transaction with `.verified` (`:938`),
        `.applied` or `.replayRejected`;
    - without one (`:951-967`): `updates.getState` with `retryRequest`, written into the stored account state if
      there is one, then `.noInnerState`;
  - `:970-1046` the Q13 comment and `handleResult`. It reads the case's `postbox`, `network`, `accountPeerId`;
  - `:1047-1051` `let _ = signal.start(next: { outcome in queue.async { handleResult(outcome) } })`.
- `:1418-1538` `standalonePollDifference()`:
  - `:1419-1424` locals;
  - `:1426-1434` `postbox.stateView()`, mapped to `AuthorizedAccountState` or `.complete()`, then `take(1)` (no hop);
  - `:1435-1510` `mapToSignal { [weak self] … }`:
    - with an inner state, the request is `postbox.transaction { currentPtsTotalLimit }` `|> castError` `|> mapToSignal { getDifference(…, date: Int32.max, …) }`,
      then `map(Optional.init)`, the AUTH_KEY_DUPLICATED catch and `retryRequest` (`:1439-1455`);
    - the answer (`:1457-1505`) is the app's minus `logDifferenceAnswer`, plus the Q3 log in the differenceTooLong
      arm (`:1468`), with `asyncResetChannels: nil` and `.verifiedKeepingStoredDate` (`:1493`);
    - without an inner state, `.single(.noInnerState)` (`:1508`);
  - `:1512-1537` `return signal |> mapToSignal { outcome -> Signal<Bool, NoError> … }` with the Q13 hop.
- `:2333-2337` the public forwarder (`impl.signalWith { … impl.standalonePollDifference().start(…) }`), which
  subscribes on the manager's queue (`QueueLocalObject.signalWith` ends in `runOn(self.queue)`).

Also: `Sync/DifferenceOutcome.swift` (the outcome type, not edited), `Sync/SyncDifference.swift:8` `finalStateWithDifference`, `Sync/SyncSnapshot.swift:530`
`initialStateWithDifference`, `PtsTotalLimit.swift:21` `currentPtsTotalLimit`, `DifferenceChainLog.swift`,
`Network.swift:1507` `retryRequest`.

### The policy table, from today's code

The spec's table (section 3.3) was written on 2026-10-14. Today's code differs from it in the rows marked
"differs":

| row | `.mainApp` today | `.notificationExtension` today | vs spec |
| --- | --- | --- | --- |
| state source | One transaction reads the state, `ios_disable_parallel_channel_reset_v2`, `pts_total_limit` (LIM, into `ptsTotalLimitBox`) and the invalidated channels of another run (validity marker). Then `deliverOn(self.queue)`. | `stateView` mapped to `AuthorizedAccountState`, otherwise `.complete()`, then `take(1)`; no hop. `stateView` never completes, so with no `AuthorizedAccountState` stored the extension waits for one. | differs: the spec names neither the `pts_total_limit` read nor the wait |
| `pts_total_limit` | Read once in that transaction. Every `retryRequest` retry resends the same value. | Read in a transaction of its own inside `retryRequest`, so it is read again before every try. | differs: no such row in the spec |
| `date` sent / replay | stored date / `.verified` | `Int32.max` / `.verifiedKeepingStoredDate` | same |
| channel resets | Asynchronous, through `addAsyncResetChannels`: the invalidated channels when the request is made, and the difference's once its final state is built. With `ios_disable_parallel_channel_reset_v2` the invalidated channels are not read at all and the difference's are reset inline (`asyncResetChannels: nil`). | Inline (`asyncResetChannels: nil`). The invalidated channels are never read. | differs in detail: the spec's "sync" is the same inline reset as the extension's, and it omits the invalidated channels |
| differenceTooLong | `.tooLong(replyPts:)`. The caller (`handleResult`, untouched here) does the rest: `DifferenceChainLog.noteTooLong`, the consecutive-reset backoff (RB), the reset held in `accountResetDisposable` (B2), and `_internal_resetAccountState`'s own stale restarts (B4). The same cycle then polls again with the events so far (G10, Q1). | `.tooLong`, logged ("leaving the reset to the app"); nothing is written; done (Q3). | differs: the spec's "account reset" is now a continued chain with backoff |
| AUTH_KEY_DUPLICATED | `.authKeyDuplicated`: the chain and the cycle end (Q2). | `.authKeyDuplicated`: done. | not in the spec |
| state changed / replay refused | `.stateChangedMeanwhile` / `.replayRejected`: the chain ends, its events are queued and a fresh poll replaces it. | done | not in the spec |
| log | `DifferenceChainLog.noteRequest` and `logDifferenceAnswer` (LOG); the caller logs the chain's end | the differenceTooLong line only | not in the spec |
| events | the caller dispatches them | the caller drops them; the replay still records its deleted ids in `messagesRemovedContext` (`applyReplay`) | same |
| missing inner state | `updates.getState`, written into the stored account state if one is stored, then `.noInnerState`. The poll is replaced, so with no stored `AuthorizedAccountState` at all it asks again and again; it never gives up. | `.noInnerState`: done, nothing fetched. With no `AuthorizedAccountState` stored it waits (row 1). | differs in detail: the no-stored-state cases |
| result hop (Q13) | `start(next: { queue.async { handleResult } })` | `Signal { queue.async { putNext; putCompletion } }` inside the last `mapToSignal` | not in the spec |

All of this is preserved exactly. The rows marked "not in the spec" are written into `DifferencePolicy`'s doc table,
except the result hop, which stays with each caller.

## Design

### `Sync/DifferencePolicy.swift` (new; `import Postbox` is fine: TelegramCore is exempt from `PostboxImportCheck`)

```swift
enum DifferencePolicy {
    case mainApp
    case notificationExtension

    /// The `date` updates.getDifference sends.
    func requestDate(storedDate: Int32) -> Int32      // .mainApp: storedDate; .notificationExtension: Int32.max
    /// How an applied difference is replayed.
    var replayPolicy: ReplayPolicy                      // .mainApp: .verified; .notificationExtension: .verifiedKeepingStoredDate
}

/// updates.getDifference from `state` (flags.0 when `ptsTotalLimit` is non-nil).
func requestDifference(network: Network, from state: AuthorizedAccountState.State, ptsTotalLimit: Int32?, policy: DifferencePolicy) -> Signal<Api.updates.Difference, MTRpcError>

/// `map(Optional.init)`, 406 AUTH_KEY_DUPLICATED as nil, `retryRequest`.
func retryingDifferenceRequest(_ request: Signal<Api.updates.Difference, MTRpcError>) -> Signal<Api.updates.Difference?, NoError>

/// The answer: nil → .authKeyDuplicated; differenceTooLong → .tooLong; otherwise build, check, hop to `queue`, replay.
func applyDifferenceAnswer(_ answer: Api.updates.Difference?, requestedFrom authorizedState: AuthorizedAccountState.State, policy: DifferencePolicy, accountPeerId: PeerId, postbox: Postbox, network: Network, queue: Queue, replayer: FinalStateReplayer, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?, possiblyDeliveredMessagesUniqueIds: @escaping () -> [Int64: PeerId]) -> Signal<DifferenceOutcome, NoError>
```

The full file is `newProdFiles[0]` of D1 in `tasks-D.json`. Every new type and function is internal.
`DifferencePolicy`'s doc carries the table above.

### `Impl.fetchAndApplyDifference(policy:)` (new, in `AccountStateManager.swift`, right before `standalonePollDifference`)

```swift
private func fetchAndApplyDifference(policy: DifferencePolicy) -> Signal<DifferenceOutcome, NoError> {
    let queue = self.queue; let postbox = self.postbox; let network = self.network
    let accountPeerId = self.accountPeerId; let replayer = self.replayer
    switch policy {
    case .mainApp:
        let currentValidityMarker = self.currentValidityMarker
        let ptsTotalLimitBox = Atomic<Int32?>(value: nil)
        return postbox.transaction { … verbatim … } |> deliverOn(self.queue) |> mapToSignal { [weak self] … in
            // with an inner state: chain log + invalidated-channel resets (verbatim), requestStartTime,
            //   let request = retryingDifferenceRequest(requestDifference(…, policy: policy))
            //   return request |> mapToSignal { answer in
            //       if let difference = answer { logDifferenceAnswer(…) }
            //       return applyDifferenceAnswer(answer, …, asyncResetChannels: disable ? nil : { peers in queue.async { self?.addAsyncResetChannels(peers: peers) } },
            //                                    possiblyDeliveredMessagesUniqueIds: { return self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary() })
            //   }
            // without one: the getState bootstrap, verbatim
        }
    case .notificationExtension:
        return postbox.stateView() |> mapToSignal { … verbatim … } |> take(1) |> mapToSignal { [weak self] state in
            // with an inner state:
            //   let request = retryingDifferenceRequest(postbox.transaction { currentPtsTotalLimit } |> castError(MTRpcError.self)
            //                                           |> mapToSignal { requestDifference(…, policy: policy) })
            //   return request |> mapToSignal { answer in
            //       if let difference = answer, case .differenceTooLong = difference { /* Q3 comment */ Logger…("…leaving the reset to the app") }
            //       return applyDifferenceAnswer(answer, …, asyncResetChannels: nil, possiblyDeliveredMessagesUniqueIds: { … })
            //   }
            // without one: .single(.noInnerState), verbatim
        }
    }
}
```

The full text is the third AccountStateManager replacement of D1 in `tasks-D.json`.

**Why the state source and the request stay per policy.** They differ in Signal shape, not only in values:

- The app's state comes from a transaction followed by `deliverOn(self.queue)`, so its `mapToSignal` runs on the
  manager's queue, where it touches `differenceChainLog` and `addAsyncResetChannels`. The extension's comes from
  `stateView |> take(1)` with no hop, so its `mapToSignal` runs on the Postbox queue.
- The app's `pts_total_limit` is read once, outside `retryRequest`. The extension's is read by a transaction inside
  the retried chain.
- One shared body would need a hop added to one side or removed from the other, or the limit read moved relative to
  the retry. Each of those changes behaviour (a real dispatch where an inline call happens today, or the reverse).

So `fetchAndApplyDifference` is one function with two arms. Each arm is the old code, verbatim except for the lines
listed below. What the two copies shared is factored out: the Api call (`requestDifference`), the
AUTH_KEY_DUPLICATED/retry tail (`retryingDifferenceRequest`) and the whole answer (`applyDifferenceAnswer`).

**Why `applyDifferenceAnswer` is a free function, not an Impl method.** It runs inside the arms' `[weak self]`
closures. Today the request and the replay go on even when the Impl is gone by then: only the removePossiblyDelivered
read and the async reset go through `self?`. An instance method would have to be called as `self?.…`, so a dead
Impl would skip the request and the replay. The free function keeps that behaviour: the two `self?` reads reach it
as closures created inside the same `[weak self]` closure, so they capture the same weak reference.

### Call sites after D1

- The pollDifference case keeps `queue`, `postbox`, `network` and `accountPeerId` (`handleResult` and `start` read
  them). `mediaBox`, `replayer` and `ptsTotalLimitBox` go with the signal into `fetchAndApplyDifference`:
  ```swift
  let signal = self.fetchAndApplyDifference(policy: .mainApp)
  ```
  `handleResult` and `let _ = signal.start(next: { outcome in queue.async { handleResult(outcome) } })` are untouched.
- The prologue line `let currentValidityMarker = self.currentValidityMarker` (`:828`) is deleted. Its only reader
  moved, and an unused `let` is an error under `-warnings-as-errors`. `fetchAndApplyDifference`'s main arm reads
  the same `let` constant.
- `standalonePollDifference()` keeps its signature (and the public forwarder is untouched):
  ```swift
  public func standalonePollDifference() -> Signal<Bool, NoError> {
      let queue = self.queue
      
      return self.fetchAndApplyDifference(policy: .notificationExtension)
      |> mapToSignal { outcome -> Signal<Bool, NoError> in   // verbatim from here, Q13 hop included
  ```
- `Sync/DifferenceOutcome.swift` is not edited. Its doc still holds after D1: the app's poll handles the outcome in
  one switch, and the extension only asks about a slice. The fix round `04203ee397` already describes both polls and
  the extension's wait.

### Line mapping (old → new) and why each is identical

Every line not listed here is verbatim. The self-check below lists every changed line.

| old | new | why identical |
| --- | --- | --- |
| `:828` prologue `let currentValidityMarker = self.currentValidityMarker` | the first line of the `.mainApp` arm | `currentValidityMarker` is a `let` on Impl. It is read in the same synchronous call (`startFirstOperation` → `fetchAndApplyDifference`), before anything is started. |
| `:836` `let mediaBox = postbox.mediaBox` (case), `:1422` (ext) | `let mediaBox = postbox.mediaBox` inside `applyDifferenceAnswer`'s `default:` arm | `Postbox.mediaBox` is a `let`. It is read when the answer arrives rather than when the signal is built: the same object, captured by the same closures. |
| `:838`/`:1424` `let replayer = self.replayer` | once, at the top of `fetchAndApplyDifference` | A computed property that builds a struct from `let`s. It is read before the signal starts, as before. |
| `:844` `let signal = postbox.transaction {` | `return postbox.transaction {` | The same expression, returned. The case binds it to `signal`, as before. |
| `:871-876`: the limit comment, and `let flags = …` | The comment is shortened. `flags` moves into `requestDifference`. | Pure arithmetic on the same `ptsTotalLimit`, evaluated just before `network.request` is called, at the same moment as before (in the outer closure, after `requestStartTime`). |
| `:890-899` `network.request(getDifference(…date: authorizedState.date…)) \|> map \|> catch \|> retryRequest` | `retryingDifferenceRequest(requestDifference(network:from:ptsTotalLimit:policy:))` | The same operators in the same order. `network.request` is called once, at the same point. `policy.requestDate(storedDate: authorizedState.date)` is `authorizedState.date` for `.mainApp`. |
| `:1439-1455` ext: `transaction \|> castError \|> mapToSignal { network.request(… Int32.max …) } \|> map \|> catch \|> retryRequest` | `retryingDifferenceRequest(transaction \|> castError \|> mapToSignal { requestDifference(…) })` | `\|>` is left-associative, so `(A \|> B \|> C) \|> D \|> E \|> F` is the same chain. `network.request` is still called inside the `mapToSignal`, on every try. The date is `Int32.max` for `.notificationExtension`. |
| `:903-906`, `:1459-1461`: `guard let difference = difference else { return .single(.authKeyDuplicated) }`, then (app) `logDifferenceAnswer` | (app) `if let difference = answer { logDifferenceAnswer(…) }`, then `applyDifferenceAnswer`'s `guard` | For nil: no log, then `.single(.authKeyDuplicated)`, as before. For an answer: the log, then the switch, in the same closure call. |
| `:1463-1469` ext: the Q3 comment and log inside the differenceTooLong arm | in the arm's `mapToSignal`, under `if let difference = answer, case .differenceTooLong = difference`, before calling `applyDifferenceAnswer` | Logged in the same closure call, right before `.single(.tooLong(…))` is returned. Nothing runs between the two. |
| `:909` comment "handleResult resets to the pts the answer carries." | a comment covering both policies | comment only |
| `:924-928` `asyncResetChannels: disable ? nil : { peers in queue.async { self?.addAsyncResetChannels(peers: peers) } }` | the same closure literal, passed as `applyDifferenceAnswer`'s `asyncResetChannels:`, which hands it to `finalStateWithDifference` unchanged | The closure is now created when the answer arrives, rather than after the stored-state check. Creating it has no effect. It captures the same `queue` and the same weak `self`, and its `queue.async` (a real dispatch from the recovery chain's thread, or inline when that is already the queue) is unchanged. In the tooLong and AUTH_KEY_DUPLICATED paths it is created and released unused. |
| `:936`/`:1491` `let removePossiblyDeliveredMessagesUniqueIds = self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()` | `let removePossiblyDeliveredMessagesUniqueIds = possiblyDeliveredMessagesUniqueIds()`, the closure being `{ return self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary() }` | Read at the same point: on `queue`, after `finalStateWithDifference \|> deliverOn(queue)`, before the transaction is built. The closure is created inside the same `[weak self]` closure, so it reads the same weak reference: empty once the Impl is gone, as before. |
| `:938` `policy: .verified` / `:1493` `policy: .verifiedKeepingStoredDate` | `policy: policy.replayPolicy` | the same values, by `DifferencePolicy.replayPolicy` |
| `:1483` ext `finalStateWithDifference(…, asyncResetChannels: nil)` | `applyDifferenceAnswer(…, asyncResetChannels: nil, …)` → `finalStateWithDifference(…, asyncResetChannels: asyncResetChannels)` | nil passed through |
| `:1426` `let signal = postbox.stateView()` … `:1512` `return signal \|> mapToSignal {` | `return self.fetchAndApplyDifference(policy: .notificationExtension) \|> mapToSignal {` | the same chain, built in the same call, on the same queue |

**Subtle points, each checked:**
- **Hops.** The app's path still has exactly two `deliverOn`s, `deliverOn(self.queue)` after the state transaction
  and `deliverOn(queue)` after `finalStateWithDifference` (the latter now in `applyDifferenceAnswer`), plus its
  `queue.async` in `start(next:)`. The extension's path still has one `deliverOn(queue)` (the same shared one) and
  its `queue.async` in the result `Signal`. No hop is added or removed, and no `Queue.async` is converted.
- **`take(1)`, `retryRequest` scope, `castError`:** unchanged, on the extension's side only.
- **What is disposed when.** The app's signal is still started with `let _ = …` and never disposed. The extension's
  is still disposed through the forwarder's `signalWith` subscription. `fetchAndApplyDifference` starts nothing.
- **Lifetimes.**
  - No `[weak self]` is added or removed: 24 → 24 on `c8f03248d4`, 16 → 16 after E2 (E1 moved others out).
  - `policy`, a payload-less enum value, is newly captured by the arms' closures and passed on to `requestDifference`
    and `applyDifferenceAnswer`. Being a trivial value, it has no lifetime effect.
  - The two new closure literals (`asyncResetChannels`, `possiblyDeliveredMessagesUniqueIds`) capture only `queue`
    and the enclosing weak `self`. The state transaction still captures only `currentValidityMarker` and
    `ptsTotalLimitBox`.
  - `replayer`, `mediaBox` and `postbox` are captured by the same closures as before.
- **Swift 6.4 shape:** no local `let` closure with a capture list. Both new closures are passed directly as escaping
  arguments.
- **Error paths:**
  - AUTH_KEY_DUPLICATED is the same `catch` (406 plus the text). Every other `MTRpcError` goes to `retryRequest`,
    which retries forever: nothing gives up.
  - `getState`'s `retryRequest` is untouched.
- **Iteration order:** none involved. The invalidated-channels loop is verbatim, over the same array.
- **Log text:** byte-identical.
  - The mismatch log reads "pollDifference initial state …" for both policies, as it did in both copies; it is now
    one line.
  - `logDifferenceAnswer` and the extension's Q3 line are unchanged.
- **Public API:** `AccountStateManager.swift`'s 74 `public`/`open` lines are identical and in the same order. The
  new file declares nothing public.

## Edits

`tasks-D.json`, entry `D1`:
- `newTestFiles`: `Tests/StateSync/NotificationExtensionPollOutcomeTests.swift` (below).
- `prod`, in order:
  1. `AccountStateManager.swift`: delete the prologue line (anchor
     `\n            let currentValidityMarker = self.currentValidityMarker\n            switch operation.content {\n`).
  2. `AccountStateManager.swift`: the pollDifference case's lines `:833-969`, from `let queue = self.queue` to the
     blank line before `// Runs on \`queue\`…`, become the four kept locals and
     `let signal = self.fetchAndApplyDifference(policy: .mainApp)`.
  3. `AccountStateManager.swift`: `standalonePollDifference`'s lines `:1418-1513`, from its signature through
     `|> mapToSignal { outcome -> Signal<Bool, NoError> in`, become `fetchAndApplyDifference(policy:)` followed by
     the new head of `standalonePollDifference`.
- `newProdFiles`: `Sources/State/Sync/DifferencePolicy.swift`.

Run: `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . D1 --check`, then `--tests`.
Recommended: run the suite once at this point. The two new tests must pass on the unrefactored code, since they are
characterization tests. Then `--prod`.

## Tests

The extension's AUTH_KEY_DUPLICATED and no-inner-state outcomes had no test (stage-3 research notes, "Paths no test
pins"), and D1 restructures exactly that code. Both are pinned first. The mismatch and refused-replay outcomes have
no known trigger (Q6) and stay review-only.

`submodules/TelegramCore/Tests/StateSync/NotificationExtensionPollOutcomeTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Two outcomes of the notification extension's poll (`standalonePollDifference`) that no other test reaches, pinned
/// before stage 4 moved the poll into `fetchAndApplyDifference(policy: .notificationExtension)`. Flow 12 and Q3 are in
/// `NotificationExtensionPollCharacterizationTests`.
final class NotificationExtensionPollOutcomeTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    /// AUTH_KEY_DUPLICATED ends the extension's poll as done (true) after one request: it is not retried, and the
    /// stored state is untouched.
    func testAuthKeyDuplicatedReportsDoneAndWritesNothing() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .error(code: 406, text: "AUTH_KEY_DUPLICATED"))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true])
    }

    /// A stored account state without an inner state (between login and the first updates.getState) ends the
    /// extension's poll as done (true) without a request: the extension does not bootstrap the state, the app's poll
    /// does.
    func testNoInnerStateReportsDoneWithoutARequest() {
        self.fixture.seedAccount(state: nil)
        self.makeStateManager()

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        XCTAssertEqual(self.server.requestNames, [])
        XCTAssertNotNil(self.fixture.accountState())
        XCTAssertNil(self.fixture.accountState()?.state)
        XCTAssertEqual(self.isUpdating.values, [true])
    }
}
```

Each test follows an existing pattern:
- The Q2 test (`DifferenceCharacterizationTests.testAuthKeyDuplicatedEndsTheCycle`) for the scripted 406.
- Flow 2 (`testNoInnerStateBootstrapsWithGetState`) for `seedAccount(state: nil)`.
- `NotificationExtensionPollCharacterizationTests` for the extension profile and `standalonePollDifference()`.
- `assertGetDifference`'s default `ptsTotalLimit: 10000` is what the extension sends with no app configuration
  (`PtsTotalLimitNotificationExtensionTests.testAbsentKeySendsTheDefaultLimit`).

## Expected count

+2: TelegramCoreTests = the count after E2 + 2. The +2 is the only number D owns. The earlier counts are what Q1's
and E's drafts add (Q1 +12, E1 +2, E2 +2, counted statically on the composition), for their pages to confirm. With
them that is 522 → **524**, plus whatever the stage-3 fix round adds. D1 alone on `c8f03248d4`: 506 → 508. Static check:
`git grep --untracked -hoP '^\s*func test[A-Za-z0-9_]*\(\)' -- submodules/TelegramCore/Tests | wc -l`. It gives
506 on `c8f03248d4`; the same pattern gave 518/520/522/524 on the composed snapshots after Q1/E1/E2/D1.

## Equivalence checks

1. **Self-check of the changed lines.** The significant lines (stripped, non-blank) of D1's three
   AccountStateManager `old` texts, compared as a multiset with their `new` texts plus `DifferencePolicy.swift`:
   220 old, 262 new, 164 common. The 56 old-only lines are:
   - the rewrites in the mapping table: the duplicated answer handling, now once in `applyDifferenceAnswer`; the two
     `let signal =` heads and `return signal`; the two request expressions and the extension's `let request =`;
     `let flags`; one copy each of `let mediaBox` and `let replayer`; the two `guard let difference = difference`;
     the two removePossiblyDelivered reads; the two replay lines with literal policies;
   - one `}`, four `} else {`, and the duplicate `|> deliverOn(queue)`, `|> map(Optional.init)`, `` |> `catch` ``,
     `|> retryRequest`, `return .fail(error)`, `return .single(nil)` and `if error.errorCode == 406 …`, each now in
     the shared function.

   The 98 new-only lines are the new declarations, their doc comments (including the table), the `switch policy`
   and `switch self` scaffolding, and the new call lines. A reviewer can redo this from `git diff -U0`: compare
   the removed and added lines with indentation stripped, adding `DifferencePolicy.swift` to the added side.
2. **Counts.** `git grep -cP '<pattern>' -- <file>` counts matching lines. Each count was checked before and after
   D1 on the tree D1 runs on (after Q1 + E1 + E2) and on `c8f03248d4` alone; the deltas are the same on both.
   `asm` is `submodules/TelegramCore/Sources/State/AccountStateManager.swift`, `pol` is
   `submodules/TelegramCore/Sources/State/Sync/DifferencePolicy.swift`.

   | pattern | asm before → after (after E2) | asm before → after (`c8f03248d4`) | pol after | reading |
   | --- | --- | --- | --- | --- |
   | `^\s*\|> deliverOn\(` | 9 → 7 | 12 → 10 | 1 | The two after `finalStateWithDifference` became the shared one. Per path: app 2, extension 1, as before. |
   | `^\s*\|> take\(1\)` | 1 → 1 | 1 → 1 | 0 | the extension's |
   | `^\s*\|> retryRequest` | 3 → 1 | 3 → 1 | 1 | `getState`'s stays; the two getDifference ones became the shared one |
   | `queue\.async \{` | 11 → 11 | 20 → 20 | 0 | no dispatch added or removed |
   | `\[weak self\]` | 16 → 16 | 24 → 24 | 0 | no capture change |
   | `Int32\.max` | 1 → 0 | 1 → 0 | 3 | one code line (`requestDate`) and two doc lines |
   | `verifiedKeepingStoredDate` | 1 → 0 | 1 → 0 | 2 | one code line and one doc line |
   | `policy: \.verified,` | 4 → 3 | 4 → 3 | 0 | the app's replay now reads `policy.replayPolicy` |
   | `errorDescription == "AUTH_KEY_DUPLICATED"` | 2 → 0 | 2 → 0 | 1 | one shared catch |
   | `"pollDifference initial state ` | 2 → 0 | 2 → 0 | 1 | one shared log line, the same text |
   | `leaving the reset to the app"` | 1 → 1 | 1 → 1 | 0 | the extension's Q3 log |
   | `logDifferenceAnswer\(` | 1 → 1 | 1 → 1 | 0 | the app's |
   | `getDifference\(flags:` | 2 → 0 | 2 → 0 | 1 | one request builder |
   | `currentValidityMarker` | 4 → 4 | 5 → 5 | 0 | the prologue `let` replaced by the arm's |
   | `addAsyncResetChannels\(peers:` | 4 → 4 | 3 → 3 | 0 | both reset sites kept (E2 adds the forwarder's call) |
   | `removePossiblyDeliveredMessagesUniqueIds \?\? Dictionary\(\)` | 3 → 3 | 3 → 3 | 0 | two closures plus processUpdateGroups' read |
   | `fetchAndApplyDifference\(policy: \.(mainApp\|notificationExtension)\)` | 0 → 2 | 0 → 2 | 0 | the two callers |
   | `Logger\.shared\.log\(` | 7 → 5 | 7 → 5 | 1 | the two mismatch logs became one |
3. **Read the two arms against the old code.** The app arm should equal old `:840-968`, and the extension arm old
   `:1426-1510` re-indented by four spaces, except for the mapping rows. In particular:
   - the transaction body is verbatim, and `deliverOn(self.queue)` stays;
   - the `if let strongSelf = self { … }` block and `requestStartTime` come before `network.request` is called;
   - the getState bootstrap is verbatim.
4. **Read `applyDifferenceAnswer` against old `:903-950` and `:1459-1505`.** The same order (guard, switch, `isSlice`,
   `initialStateWithDifference`, the check, `finalStateWithDifference`, `deliverOn(queue)`, pre-cached resources,
   the removePossiblyDelivered read, the transaction), and the same returns.
5. **The case and `standalonePollDifference`'s tail.** `handleResult`, `signal.start` and the Q13 `Signal` are
   unchanged (`git diff` shows no line inside them).
6. **Public API:** the lines matching `public |open ` in `AccountStateManager.swift` are the same 74, in the same
   order, before and after. Check with
   `git show HEAD:submodules/TelegramCore/Sources/State/AccountStateManager.swift | grep -E 'public |open ' > /tmp/before`,
   then `grep -E 'public |open ' submodules/TelegramCore/Sources/State/AccountStateManager.swift | diff /tmp/before -`,
   which must print nothing. `standalonePollDifference`'s signature line is among them. `DifferencePolicy.swift`
   has no `public` or `open`. There are 74 such lines both on `c8f03248d4` and after E2.

Verified on scratch copies of `c8f03248d4`, of `c8f03248d4` + Q1 + E1 + E2 (the drafts' own move scripts and JSON,
in order), and of `0ec844e197`:
- `apply_task.py D1 --check/--tests/--prod` succeeded;
- `swiftc -parse` passes on every changed file;
- TelegramCore's `Sources` typecheck against bazel's prebuilt dependency modules with the target's own flags
  (`-warnings-as-errors` included), and pass `-emit-sil -wmo`;
- `Tests` typecheck against the emitted module. The only warnings are the three pre-existing ones in
  `MultipartUploadTests.swift`, `ResetBackoffTeardownTests.swift` and `StateSyncFixture.swift`.

Not built or run.

## Commit message

```
TelegramCore: one getDifference attempt for the app and the extension

DifferencePolicy (.mainApp, .notificationExtension) names what the main app's
poll and the notification extension's standalonePollDifference do
differently: the stored state they read and how, where pts_total_limit is
read relative to the retry, the date sent and the replay policy, the
channel resets, the differenceTooLong, AUTH_KEY_DUPLICATED and missing-state
outcomes, the logs, the events. Impl.fetchAndApplyDifference(policy:) builds
the attempt for either and comes to one DifferenceOutcome.

The state source and the request stay per policy, because their Signal
shapes differ (a hop to the queue after the app's transaction, the
extension's take(1) without one, the limit read inside or outside the
retry). What the two copies shared is now one: the getDifference call
(requestDifference), AUTH_KEY_DUPLICATED as nil with every other error
retried (retryingDifferenceRequest), and the answer's replay
(applyDifferenceAnswer), a free function so a manager gone mid-request
still replays the answer as before.

Behaviour-preserving: no hop, retry or capture is added or removed, and the
log lines are byte-identical. The extension's AUTH_KEY_DUPLICATED and
no-inner-state outcomes are pinned first (NotificationExtensionPollOutcomeTests).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Assumed earlier edits (Q1, E1, E2)

D1's three `old` texts are `c8f03248d4` text, and Q1, E1 and E2 as drafted leave every one of them byte-identical.
`apply_task.py D1 --check` passed on the composition. What D1 relies on in their output:

- **Q1** rewrote `startFirstOperation`'s head to
  `guard let operation = self.operations.startHead() else {\n                return\n            }` and kept
  `let currentValidityMarker = self.currentValidityMarker` and `switch operation.content {` after it. Replacement 1's
  anchor is those two lines. Q1 does not touch the pollDifference case's signal or `standalonePollDifference`.
- **E2** keeps `private func addAsyncResetChannels(peers: [(peer: Peer, pts: Int32?)])` on the Impl, as the guard
  plus `self.channelResetCoordinator.addAsyncResetChannels(peers: peers)`. D1's two call sites,
  `strongSelf.addAsyncResetChannels(peers: invalidatedChannels)` (`:884`) and
  `self?.addAsyncResetChannels(peers: peers)` inside `queue.async` (`:926`), are therefore unchanged in both `old`
  and `new`. If a later version of E renames that member, use its spelling in both. The `queue.async` around the
  second must stay.
- **E1** keeps `replayer`, `messagesRemovedContext` and `removePossiblyDeliveredMessagesUniqueIds` on the Impl. The
  lines it removes from `AccountStateManager.swift` all lie outside D1's three `old` texts. That is why the per-file
  totals in the counts table are lower after E2 (`[weak self]` 24 → 16, `queue.async {` 20 → 11, `deliverOn` 12 → 9);
  D1's deltas are the same on both trees.
- Nothing in `standalonePollDifference` (replacement 3's `old`) is in Q1's or E's regions.

## Notes for later tasks

- **N:** `fetchAndApplyDifference` is a private Impl member read by the pollDifference case body. N1's member scan
  must make it internal if the runner moves out of the file. It reads these members: `queue`, `postbox`, `network`,
  `accountPeerId`, `replayer`, `currentValidityMarker`, `differenceChainLog`, `addAsyncResetChannels`,
  `removePossiblyDeliveredMessagesUniqueIds`. The prologue line `let currentValidityMarker = self.currentValidityMarker`
  that `move_N1.py`'s docstring names no longer exists after D1. After E2, `currentValidityMarker` is read by the
  `.mainApp` arm and by the lazy `channelResetCoordinator`'s initializer. `fetchAndApplyDifference` is not an operation
  runner: it serves both the pollDifference runner and `standalonePollDifference`.
- **Q2:** the doc text "the `pollDifference` operation" appears twice in `DifferencePolicy.swift`, and D2 adds a
  "pollDifference operation" to `AccountStateManager.swift`. Q2's rename should cover them. The log string
  `"pollDifference initial state …"` is a log line: keep it byte-identical.
