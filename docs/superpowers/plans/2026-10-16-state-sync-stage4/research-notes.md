# State sync stage 4: cross-area research notes

The cross-area checker wrote these notes on 2026-10-16, after the four areas (Q, E, D, N) had drafted their tasks.
The binding text is in two places: section 3 and Constraints of the spec
(`docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`), and each `task-<ID>.md`. These notes record:
- how the eight tasks compose;
- what was checked, and how;
- what the checker changed;
- what is left for reviewers or the owner to decide.

Nothing here was built with Bazel or run as a test. The checks are:
- scratch compositions;
- `swiftc -parse`;
- module typechecks with the build's own flags;
- public-API dumps;
- greps.

The suite (`run-make.sh test`) is still the gate for every task.

## Baseline

- The areas drafted against **`c8f03248d4`** (506 TelegramCoreTests by a static count of `func test…()`, the
  figure the task gives).
- The worktree has since moved to **`162509cba2`**: the stage-3 fix round, `04203ee397`, `0ec844e197`,
  `99876ca281` and `162509cba2`. That round touches files stage 4 also touches:
  - `AccountStateManager.swift`: one comment inside the poll's `handleResult`, which becomes 3 lines instead of 2;
  - `StateReplayPolicy.swift`: `FinalStateReplayer` moves to `Sync/FinalStateReplayer.swift`, and a doc changes;
  - `StateSyncFixture.swift` / `StateSyncTestCase.swift`: `makeChannel` / `seedChannel` gain an `accessHash`;
  - four new tests, so **510** tests at `162509cba2`.
- **None of those changes touches an anchor of any task.** The whole plan composes on `162509cba2` unchanged; see
  Composition. The pages' "Today" line numbers are `c8f03248d4`'s. In `AccountStateManager.swift` they shift by
  +1 after line 979 at `162509cba2`.

## Order of tasks (one commit each)

| # | Task | Commit subject | How to apply |
| --- | --- | --- | --- |
| 1 | Q1 | TelegramCore: StateOperationQueue owns the operation queue's placement rules | `apply_task.py Q1 --check`, `--tests` (RED: no `StateOperationQueue`), `--prod` |
| 2 | E1 | TelegramCore: AccountStateEventHub owns the state manager's event pipes and the processEvents fan-out | `move_E1.py --dry-run`, `move_E1.py`, then `apply_task.py E1 --check/--tests/--prod` (one new test file) |
| 3 | E2 | TelegramCore: ChannelResetCoordinator owns the asynchronous channel resets | `move_E2.py --dry-run`, `move_E2.py`, then `apply_task.py E2 --check/--tests/--prod` (test file + one doc line) |
| 4 | D1 | TelegramCore: one getDifference attempt for the app and the extension | `apply_task.py D1 --check`, `--tests` (run the suite here: characterization tests), `--prod` |
| 5 | D2 | TelegramCore: finishPollCycle is the only place isUpdating goes false | `apply_task.py D2 --check`, `--prod` (no test part) |
| 6 | Q2 | TelegramCore: the state operation kinds take the spec's names | `move_Q2.py --dry-run`, `move_Q2.py`, then `apply_task.py Q2 --check/--tests/--prod` (anchors are post-rename text) |
| 7 | N1 | TelegramCore: AccountStateManager.Impl is internal, with what its runners read | `move_N1.py --dry-run`, `move_N1.py` (JSON entry empty) |
| 8 | N2 | TelegramCore: one runner per operation kind, in AccountStateManager+<Kind>.swift | `move_N2.py --dry-run`, `move_N2.py`, `git add` the 8 new files (JSON entry empty) |

`apply_task.py` reads every `tasks-*.json` in this directory. The move scripts and `n_impl_switch.py` (N's shared
reader) sit next to it. Every move script refuses a second run, and so does every JSON entry: an `old` text is
gone once applied. A run after `run-make.sh test` must stay green after every task.

## Per-area summary

- **Q (operation queue).**
  - Q1 moves the operations array and every placement rule into `struct StateOperationQueue`
    (`Sources/State/Sync/StateOperationQueue.swift`), with `struct Entry` replacing the class
    `AccountStateManagerOperation`.
  - The rules it owns: add first/last; replace-with-poll; insert event delivery; merge into a trailing collect; the
    barrier's step aside, subscribers and incoming ids; the pop-then-check completions with their assert-only
    mismatch handling.
  - Impl keeps the asserting accessor, its queue hops, the id counter and every `startFirstOperation()` call.
  - Q2 renames the kinds to the spec's names, through `move_Q2.py`, a token-classifying renamer that leaves strings
    alone. It splits the collect into `batchUpdates(groups)` (timeout 0) and a payload-less `gapWait`.
  - Q2 also turns the mutable static `gapWaitTimeout` into an init parameter of `AccountStateManager.init` (internal,
    default `defaultGapWaitTimeout = 2.0`) and of `Impl.init`. The harness passes `StateSyncFixture.gapWaitTimeout`
    (0.05).
  - 12 + 1 unit tests.
- **E (collaborators).**
  - E1 moves the ~25 pipes, the subscriber contexts, the two fan-out disposables and the `processEvents` fan-out
    into `final class AccountStateEventHub` (`Sources/State/AccountStateEventHub.swift`), using `move_E1.py`.
  - The fan-out has three phases, in the code's order:
    1. `dispatch(_:completed:)` starts the notification transaction;
    2. it then runs the synchronous fan-out;
    3. on the transaction's delivery come `notificationMessages`, then the completion, then
       `dispatchAfterNotificationMessages(_:)`.
  - The outer `AccountStateManager` is byte-identical: Impl forwards every accessor, plus nine `fileprivate` pipe
    forwarders.
  - E2 moves the asynchronous channel resets into `final class ChannelResetCoordinator`
    (`Sources/State/ChannelResetCoordinator.swift`), with `move_E2.py`. Impl holds it in a `private lazy var`, and it
    calls back through a weak `cycleEnded` closure. The flags are renamed `differenceChainEnded` / `allChannelsDone`.
  - 2 + 2 unit tests.
- **D (difference).**
  - D1 adds `enum DifferencePolicy` and three free functions (`requestDifference`, `retryingDifferenceRequest`,
    `applyDifferenceAnswer`) in `Sources/State/Sync/DifferencePolicy.swift`, plus
    `Impl.fetchAndApplyDifference(policy:)`, which both pollers use.
  - The state read and the request are built per policy, because their Signal shapes differ. The answer handling is
    shared.
  - D2 routes `channelResetsEnded` through `finishPollCycle`, so `currentIsUpdatingValue = false` has one writer.
  - 2 characterization tests (notification extension: AUTH_KEY_DUPLICATED, no inner state).
- **N (runners).**
  - N1 makes `Impl` internal (`final class Impl`) and widens the 21 members the runners read. It also spells
    `operationTimer` as `SwiftSignalKit.Timer?`. Access modifiers only; no line is added or removed.
  - N2 moves each `startFirstOperation()` case body verbatim into a `run<Kind>` method of
    `extension AccountStateManager.Impl`, one file per kind: 8 files once Q2 has split the collect.
    `startFirstOperation()` becomes a dispatcher switch with one-line cases.
  - No tests.

## Composition result

The driver is `scratchpad/s4-plan/check/compose.sh <commit> <name>`. It works on a fresh `git archive` of
`submodules/TelegramCore` and runs every task in plan order: each move script's `--dry-run` and then the real run,
and each JSON entry `--check`, `--tests`, `--prod`. It takes a snapshot after every task.

- **On `c8f03248d4`: every step succeeds, and so does the full chain.** Script outputs:
  - E1: `verified: 5 context classes, 63 region units (25 accessors, 9 forwarded pipes), 19 functions (13 forwarded), 76 deferred and 81 synchronous fan-out lines moved; 489 moved non-blank lines, 58 rewritten, 3 glue lines`.
  - E2: `verified: 14 + 12 class lines, 75 addAsyncResetChannels body lines, 5 finishPollCycle branch lines, 54 checkChannelOperationsCompletion lines moved (147 non-blank); 5 flag rewrites; 8 + 5 cycle-end lines replaced by cycleEnded calls`.
  - Q2: `OK: 129 renames in 17 files`, then 32 JSON replacements (15 test, 17 production).
  - N1: `21 declaration line(s) lose private/fileprivate; 1 typealias spelling(s)`.
  - N2: `8 runners in 8 files, 243 significant body lines moved; rewrites: none`.
- **On `162509cba2` (the worktree's HEAD): the same chain succeeds unchanged.** The differences:
  - Q2 makes `132 renames in 18 files`, because the new `FinalStateReplayer.swift` docs and one test carry backticked
    names;
  - N2 moves 244 body lines, because the poll comment is one line longer.

  Nothing needs re-anchoring.
- **`swiftc -parse`** passes on every Swift file that changes at each step (both bases).
- **Module typecheck** of every snapshot uses `scratchpad/s4-plan/check/tc/typecheck.py`: the flags of the build's
  `TelegramCore.swiftmodule-0.params`, against bazel's prebuilt dependency modules, with `-warnings-as-errors`, and
  writing nothing under bazel-out. For every snapshot of both bases, four steps exit 0:
  - Sources typecheck;
  - `-emit-sil -wmo`, for definite initialization and the lazy initializer;
  - module emit;
  - Tests typechecked against the emitted module.

  That is 32 of 32 on `c8f03248d4` and 35 of 35 on `162509cba2`, base included. The only test warnings are the
  three pre-existing ones (`MultipartUploadTests.swift:42`, `ResetBackoffTeardownTests.swift`,
  `StateSyncFixture.swift`).
- **The interfaces agree.** The module typechecks, so the names agree, and N's scripts run on the composed tree.
  - N1's member scan sees E's `eventHub`, D's `fetchAndApplyDifference`, Q2's `gapWaitTimeout`,
    `insertDispatchEvents` and `postponeStateBarrier`.
  - N2's switch has exactly Q2's eight labels.
- **A stale claim.** N's open issue "D1's JSON does not apply on top of Q1→E1" described an earlier D draft. D1
  applies on Q1 → E1 → E2 in both compositions.

## Fixes made by the checker

1. **Q2, one test replacement** (`tasks-Q.json`; Q2 has 15 test replacements now). After `move_Q2.py`,
   `Tests/StateSync/PushCharacterizationTests.swift:8` still read ``(`collectUpdateGroups` / `processBatch`)``.
   - The cause: the script leaves `collectUpdateGroups` to the JSON split, whose entries cover code only.
   - The fix renames it to ``(`batchUpdates` / `processBatch`)``. The line is the same at `162509cba2`.
   - After the fix, `collectUpdateGroups` occurs nowhere in TelegramCore (13 lines before Q2, 0 after).
2. **Q2, one production replacement** (`tasks-Q.json`; Q2 has 17 production replacements now). D2's new doc of
   `currentIsUpdatingValue` said "is set true when a pollDifference operation starts". It was prose, so the script
   printed it and left it.
   - This stage writes that doc, so Q2 now renames it to `` `fetchDifference` ``, backticked and rewrapped within
     120 columns.
   - `pollDifference` is left in Sources only in the `"pollDifference initial state …"` log string, which stays
     byte-identical by design.
3. **Pages.**
   - `task-Q2.md`:
     - the replacement counts;
     - the two edits listed under Edits;
     - the composed-tree numbers of its equivalence table (12 → 0 for `insertProcessEvents|postpone…`; 1 → 1 for
       the log string, 2 → 2 at `162509cba2`; 11 → 11 `queue.async`);
     - the new `collectUpdateGroups` row;
     - the composed-tree prose hits.
   - `task-N2.md`:
     - check 4's composed numbers (`SignalKitTimer` 3 → 4, the typealias in `+BatchUpdates.swift` and
       `+GapWait.swift`) and checks 1/2 giving 8;
     - a "Cross-area check" bullet under Verified.
   - `task-E2.md` check 3: the regex over the parent's moved region matches 11 lines on the tree E1 leaves, not 8.
     It also hits E1's three `eventHub.notifySignificantStateUpdateCompleted()` lines, so it detects more, not less.

   Every other page grep was rerun on the composed snapshots, before and after its task
   (`check/pagegreps.py`, 70 checks). Each detects what it claims. The only differences from the pages' numbers are
   the composed-tree ones now written on the Q2 and N2 pages. The E1 hub's public-line check and E2's coordinator
   regex are after-only by nature, since the file is new; the parent-region reading above shows that the latter
   detects.

After the fixes, both compositions were rerun from scratch, and every step was OK. Then:
- Q2, N1 and N2 were typechecked again on both bases, 24 of 24 exits 0: sources, SIL, emit and tests.
- Their public-API dumps are identical to their base's.
- The `c8f03248d4` and `162509cba2` base dumps are byte-identical to each other, so the stage-3 fix round changed
  no public API either.

## Interface table (composed tree)

| Provided by | Declaration (all internal) | File | Used by |
| --- | --- | --- | --- |
| Q1/Q2 | `enum StateOperation` (`fetchDifference(Int32, AccountFinalStateEvents)`, `batchUpdates([UpdateGroup])`, `gapWait`, `processBatch([UpdateGroup])`, `custom(Int32, Signal<Void, NoError>)`, `stateBarrier(Int32, [MessageId], subscribers)`, `dispatchEvents(Int32, AccountFinalStateEvents)`, `replayPrebuilt(AccountFinalState, () -> Void)`) | `Sync/StateOperationQueue.swift` | Impl, every runner |
| Q1/Q2 | `struct StateOperationQueue` (`Position`, `Entry`, `entries`, `first`, `isEmpty`, `startHead()`, `add(_:at:) -> Bool`, `absorbUpdateGroups(_:) -> Bool`, `replace(with:nextId:)`, `insertEvents(id:events:)`, `barrierStepsAside() -> Bool`, `assertBarrierIsLast()`, `addBarrierSubscriber(id:_:) -> Bool`, `removeBarrierSubscriber(id:)`, `addIncomingMessageIdsToBarriers(_:)`, `popFetchDifference()`, `popBatchUpdates()`, `popGapWait()`, `popProcessBatch()`, `popCustom(id:)`, `popDispatchEvents(id:)`, `popStateBarrier(id:)`, `popReplayPrebuilt()`) | same | Impl through `var operations` (asserts `queue.isCurrent()` on get and set) |
| E1 | `final class AccountStateEventHub`: `init(queue:postbox:network:callSessionManager:peerInputActivityManager:updateConfigRequested:isPremiumUpdated:)`, `dispatch(_:completed:)`, `dispatchAfterNotificationMessages(_:)`, `notifySignificantStateUpdateCompleted()`, 25 accessors, 9 pipes, the subscription and notify functions | `AccountStateEventHub.swift` | Impl (`let eventHub`, built in `init`, held only there), `runDispatchEvents`, `finishPollCycle` |
| E2 | `final class ChannelResetCoordinator`: `init(queue:accountPeerId:postbox:network:currentValidityMarker:replayer:cycleEnded:)`, `addAsyncResetChannels(peers:)`, `endDifferenceChain(events:) -> Bool` | `ChannelResetCoordinator.swift` | Impl's `private lazy var channelResetCoordinator`; called from Impl's guarded `addAsyncResetChannels` and from `finishPollCycle`; calls back `cycleEnded` → `Impl.channelResetsEnded(events:startsFirstOperation:)` |
| D1 | `enum DifferencePolicy` (`.mainApp`, `.notificationExtension`; `requestDate(storedDate:)`, `replayPolicy`), `requestDifference(network:from:ptsTotalLimit:policy:)`, `retryingDifferenceRequest(_:)`, `applyDifferenceAnswer(_:requestedFrom:policy:accountPeerId:postbox:network:queue:replayer:asyncResetChannels:possiblyDeliveredMessagesUniqueIds:)` | `Sync/DifferencePolicy.swift` | `Impl.fetchAndApplyDifference(policy:)` |
| D1 | `Impl.fetchAndApplyDifference(policy:) -> Signal<DifferenceOutcome, NoError>` | `AccountStateManager.swift` | `runFetchDifference` (`.mainApp`), `standalonePollDifference` (`.notificationExtension`; public signature unchanged) |
| D2 | `Impl.finishPollCycle(events:)`, the only `currentIsUpdatingValue = false` | `AccountStateManager.swift` | `runFetchDifference`'s applied-final and AUTH_KEY_DUPLICATED arms; `channelResetsEnded` |
| Q2 | `AccountStateManager.defaultGapWaitTimeout` (static let 2.0); `AccountStateManager.init(…, gapWaitTimeout: Double = defaultGapWaitTimeout)` (internal); `Impl.init(queue:gapWaitTimeout:…)`; `Impl.gapWaitTimeout` | `AccountStateManager.swift` | `runGapWait`; the harness (`StateSyncFixture.makeStateManager`, `ResetBackoffTeardownTests`) |
| N2 | `runFetchDifference(currentEvents:)`, `runBatchUpdates()`, `runGapWait()`, `runProcessBatch(groups:)`, `runCustom(operationId:signal:)`, `runDispatchEvents(operationId:events:)`, `runStateBarrier(pollId:preMessageIds:preSubscribers:)`, `runReplayPrebuilt(finalState:completion:)` | `AccountStateManager+<Kind>.swift` | `startFirstOperation()`, one call each |

**The completion path, as composed.** Every runner ends on the queue in the same way:
1. It pops the head through the queue's `pop<Kind>`. The pop removes the head unconditionally and then checks its
   kind (and the id, for custom and dispatchEvents). Every pop asserts on a mismatch except `popFetchDifference`;
   the barrier's id is only asserted.
2. It acts on the outcome.
3. It calls `startFirstOperation()`.

The shapes the spec's "finishing through one place" cannot absorb (N2's page, named not built):
- the differenceTooLong arm pops only after the reset completes;
- the barrier's first step pops without a check (`barrierStepsAside`);
- the replay calls `completion()` after the start, mismatch or not.

`removeFinishedPoll()` resets `consecutiveResetCount` and then pops.

## Counts (TelegramCoreTests)

| After | `c8f03248d4` base | `162509cba2` base | Added by the task |
| --- | --- | --- | --- |
| (base) | 506 | 510 | |
| Q1 | 518 | 522 | `StateOperationQueueTests` +12 |
| E1 | 520 | 524 | `AccountStateEventHubTests` +2 |
| E2 | 522 | 526 | `ChannelResetCoordinatorTests` +2 |
| D1 | 524 | 528 | `NotificationExtensionPollOutcomeTests` +2 |
| D2 | 524 | 528 | — |
| Q2 | 525 | 529 | `StateOperationQueueTests` +1 (`testUpdateGroupsAreDroppedByATrailingGapWait`) |
| N1 | 525 | 529 | — |
| N2 | 525 | 529 | — |

These are static counts on the composed snapshots. The 506 matches the task's figure. None of the 19 new tests
has run yet. The pages state their counts relative to the earlier tasks, and they agree with this table.

## Equivalence read of the composed result (against `c8f03248d4`; the same on `162509cba2`)

### Queue hops: every one, before → after

Sites are paired by identical code line (comments stripped, `strongSelf.` → `self.`, operation names normalised;
`scratchpad/s4-plan/check/hopsites.py`). Totals over `Sources/State`:
- `queue.async`: 20 → 20;
- `deliverOn(`: 14 → 13;
- `runOn(`: 1 → 1;
- `|> delay(`: 1 → 1;
- `combineLatest(queue:`: 1 → 1.

Nothing is converted. No dispatch is added where an inline call ran, and none is removed.

| c8f03248d4 `AccountStateManager.swift` | Role | Composed location |
| --- | --- | --- |
| `:456` `reset` `self.queue.async { [self] in` | ingress | `AccountStateManager.swift:397` |
| `:470` `combineLatest(queue: self.queue, …)` | qts acknowledgement | `:411` |
| `:496` `addUpdates`, `:502` `addUpdateGroups`, `:521` `addReplayAsynchronouslyBuiltFinalState` | ingress | `:437`, `:443`, `:454` |
| `:560` `addCustomOperation` `|> runOn(self.queue)` | ingress | `:493` |
| `:620` `addOperation` `self.queue.async` | internal helper, always called on the queue, so it runs inline (kept; see Remaining) | `:501` |
| `:925` async-reset callback `queue.async { self?.addAsyncResetChannels }` | ingress from channel recovery | `:676` (inside `fetchAndApplyDifference`) |
| `:1048` `queue.async { handleResult(outcome) }` (Q13) | result hop | `AccountStateManager+FetchDifference.swift:100` |
| `:1531` `standalonePollDifference`'s Q13 block | result hop | `AccountStateManager.swift:766` |
| `:1615` / `:1623` `pollStateUpdateCompletion` add / remove | ingress | `:808` / `:816` |
| `:1638`, `:1720`, `:1747`, `:1774`, `:1801`, `:1828` subscriber registrations | ingress | `AccountStateEventHub.swift:393`, `:475`, `:502`, `:529`, `:556`, `:583` |
| `:1684`, `:1695`, `:1706` `modify…` | ingress (called through `impl.with`, inline) | `AccountStateEventHub.swift:439`, `:450`, `:461` |
| `:1902` `removePossiblyDeliveredMessages` | ingress | `AccountStateManager.swift:914` |
| `:701` reset delivery, `:763` reset replay delivery | results from Postbox / network | `ChannelResetCoordinator.swift:141`, `:219` |
| `:869` poll state transaction `|> deliverOn(self.queue)` | result | `AccountStateManager.swift:649` |
| `:929` (app) and `:1484` (extension) `finalStateWithDifference |> deliverOn(queue)` | result | **one shared line** `Sync/DifferencePolicy.swift:108` (D1). Each path still makes exactly one hop there |
| `:997` `|> delay(resetDelay, queue:)`, `:1003` reset completion | timer, result | `AccountStateManager+FetchDifference.swift:49`, `:55` |
| `:1083`, `:1101` processUpdateGroups | results | `AccountStateManager+ProcessBatch.swift:23`, `:41` |
| `:1143` custom | result | `AccountStateManager+Custom.swift:19` |
| `:1281` notification transaction | result | `AccountStateEventHub.swift:256` |
| `:1339` barrier `help.test`, `:1359` its second (always inline) `deliverOn` | result | `AccountStateManager+StateBarrier.swift:19`, `:34` |
| `:1378` replay | result | `AccountStateManager+ReplayPrebuilt.swift:24` |
| `:1412` `standaloneReplayAsynchronouslyBuiltFinalState` | result | `AccountStateManager.swift:596` |

Every other delta in the token counts has a named cause.
- `postbox.transaction` 13 → 12: the two replay transactions (`:937` app, `:1492` extension) are now one in
  `applyDifferenceAnswer` (`DifferencePolicy.swift:116`). The poll's state transaction and the getState bootstrap
  stay at `:624` / `:687`, and the extension's limit read stays inside `retryingDifferenceRequest` (`:715`).
- `Logger.shared.log` 8 → 7: the two `"pollDifference initial state …"` lines are now one, with the same text.
- `.start(` 56 → 57 and `SignalKitTimer(` 1 → 2: Q2 splits the one timer arm into two, each with
  `operationTimer.start()`.
- `[weak self]` 24 → 26: E2's `cycleEnded` closure (`AccountStateManager.swift:168`) and Q2's second timer arm.
- `assertionFailure` 10 → 11: `popGapWait`, from the split.
- `.putNext(` 42 → 40: the three significant-update `putNext`s are now one, in
  `notifySignificantStateUpdateCompleted()`.
- `currentIsUpdatingValue =` 5 → 3: D2. What is left is the declaration, the poll start and `finishPollCycle`.

### Iteration order and optional-valued writes

These were compared as multisets of stripped lines over `Sources/State` (`check/linesets.py`).
- `for` loops: 1059 → 1058. The one removed is the duplicated `preCachedResources` loop (D1). The rest are Q1's
  local renames and `self.operations` → `self.entries`, all over arrays.
- `sorted(`: 33 → 33. `channelResults.sorted(by: { $0.key < $1.key })` moved verbatim.
- `removeValue`: 81 → 81; `updateValue`: 3 → 3; `merge(`: 30 → 30.
- Subscript writes: 1042 → 1042. The differences are array-entry rewrites (`operations[i] = operation` →
  `entries[i] = Entry(isRunning:…)`). No optional-valued dictionary write changed.
- `pendingChannels` stays `[PeerId: ChannelOperationData]` and `channelResults` stays
  `[PeerId: AccountMutableState]`. `updatedWebpageContexts`' iteration and its nil-key comment moved verbatim.
- The `?? Dictionary()` reads (2) moved into D1's `possiblyDeliveredMessagesUniqueIds` closure. It is still read on
  the queue, after the `deliverOn` and just before the replay transaction.

### Error paths, Signal semantics

- AUTH_KEY_DUPLICATED is still caught per request, inside `retryRequest`'s retry scope, in both pollers. The
  extension still re-reads `pts_total_limit` on every try, and the app still reads it once in the state
  transaction.
- `take(1)` stays on the extension's `stateView`, with no hop added.
- The extension's differenceTooLong log still comes before the `.tooLong` result. `logDifferenceAnswer` still
  follows the nil check (app only).
- Every `help.test` error and completion still calls `completed()`.
- No `then`, `afterDisposed` or `|> take` was added or removed. `.dispose()` stays 7 → 7.

### Retain, lifetime, disposal (teardown-only changes, as the pages state)

- **E1.** `reportMessageDeliveryDisposable` and `updateEmojiGameInfoDisposable` are now disposed in the hub's
  `deinit`, after the Impl's `deinit` body. They used to be disposed inside it. The pipes and promises are now
  created at the end of `Impl.init`, where they used to be property initializers. The hub is held only by Impl, and
  `eventHub` is never captured.
- **E2.** The reset's first `postbox.transaction` `mapToSignal` closure reads `self.accountPeerId` etc. That `self`
  used to be the Impl and is now the coordinator. So the Impl's `deinit`, and the hub's, can run before that
  transaction finishes. The reset itself is cancelled at the same point as before.
- **D1.** `mediaBox` is now read per answer (`postbox.mediaBox`, a `let`, so the same object). Every closure that
  touches the Impl still captures it weakly.

### Public API

- `swift-api-digester -dump-sdk` (`check/apidump.py`) dumps the emitted module of every snapshot. Each dump is
  byte-identical to its base's, on both bases. A negative control, one extra `public func`, makes the dump differ.
- The textual multiset of TelegramCore Sources lines containing `public`/`open` goes 11,650 → 11,651. The one added
  line is a **false positive**: the word "open" in ChannelResetCoordinator's doc ("isUpdating stays true (still
  open)").
- The 74 `public` lines of `AccountStateManager.swift` are identical and in order. The outer class is
  byte-identical to `c8f03248d4`'s except for three things, all internal:
  - Q2's `init` parameter and its forwarding;
  - the static `gapWaitTimeout` → `defaultGapWaitTimeout`;
  - N1's `final class Impl` line.

  The five file-scope context classes above it went with E1. Every new type is internal.
  `AccountStateManager.init` was internal already.

### Swift 6.4 shape, UIKit, availability, Postbox lists

- **The four local `let … = { [weak self] … }` closures are the same four as before**: `handleResult` and three
  `completed`. All four escape, and they capture only `let` parameters. No new one has the miscompile shape (local,
  weak, capturing a `var`, never escaping).
- No UIKit, no `Display`, no `@available` / `#available` in the new files.
- `submodules/TelegramCore/` is in `PostboxImportCheck.py`'s `EXEMPT_PREFIXES`, so neither allow-list changes. The
  new files `import Postbox` as the code they came from did.
- The Bazel `srcs` glob (`Sources/**/*.swift`) and SwiftPM's `path: "Sources"` both pick up the new files.

## Spec deviations (the code moved on since 2026-10-14; each page follows the code)

- **3.1.**
  - `fetchDifference` keeps its `(id, events)` payload: the chain's events travel in it (the Q1 audit fix).
  - The pop-then-check rule is typed pops in the queue rather than in the completions.
  - The queue also owns the barrier's subscriber join/leave and the incoming ids added after an event delivery.
  - `popProcessBatch` returns `Bool`.
  - The gap-wait timeout is a parameter of both inits, because Impl owns the timer.
- **3.2.**
  - "Finishing through one place" is named in the docs, not built as a helper (N2's page gives the four shapes that
    do not fit).
  - The always-on-queue helper conversion is not done (see Remaining).
  - With D1, the poll runner takes only `currentEvents`; N's draft summary named `currentValidityMarker` too.
- **3.3, the `DifferencePolicy` table.** The spec's row "differenceTooLong: account reset" predates the
  differenceTooLong plan.
  - Today the main app's attempt answers `.tooLong`. The caller then notes the chain log, applies the
    consecutive-reset backoff (`consecutiveResetDelay`), holds the reset in `accountResetDisposable` and polls again
    **in the same cycle** (G10/Q1).
  - The extension: done, logged, nothing written. That matches the spec; the extension never resets.
  - The app reads `pts_total_limit` in its state transaction; the extension reads it before every try.
  - The main app with no stored inner state loops `getState`, then polls again: it never gives up. The extension
    waits on `stateView` for an `AuthorizedAccountState`, then reports `.noInnerState`.
  - The rows the spec does not have (AUTH_KEY_DUPLICATED, stateChanged/replayRejected, logs, the Q13 hop) are in
    `DifferencePolicy`'s doc.
- **3.4.** The code starts the notification transaction first and then runs the synchronous fan-out; the spec says
  the reverse. The page follows the code. `isUpdating`, `appliedQtsPromise` and the queue's steps stay in Impl.
- **3.5.** `associatedDifferenceId` was deleted in stage 1, so there is nothing to delete. Q9's pinned window works
  since `e28b87763f`; the replay-twice race and the AUTH_KEY_DUPLICATED half stay open, documented with C1 on the
  coordinator. The end of a cycle is `endDifferenceChain(events:) -> Bool` plus `cycleEnded`.
- **3.6.** At `c8f03248d4` there are three false writes, and two after E2. D2 leaves one. The poll start's `= true`
  is not an end and stays.

## Equivalence risks per task (what the harness does not pin)

- **Q1.**
  - Value semantics: one get, mutate, set of the asserting accessor per call. The only closure the queue runs while
    mutating is the non-escaping `nextId`, which touches another stored property.
  - The mismatch asserts trap under XCTest, so no test exercises a mismatch.
  - The 3000-seed differential ran against stubs, not the real Impl.
  - Reviewers should check each moved loop beside its old text: the merged barrier's id is drawn after the new
    poll's, and only when there is something to merge.
- **E1.**
  - The three-phase order of `dispatch` against `c8f03248d4:1150-1330`.
  - The deinit order of the two fan-out disposables (teardown only).
  - The nine `fileprivate` pipe forwarders must stay in `AccountStateManager.swift`, because the outer class reads
    them.
- **E2.**
  - The teardown lifetime change above.
  - The coordinator is built lazily on its first use (the first `finishPollCycle`); that has no side effect.
  - Both `cycleEnded` calls come after `currentChannelOperationsContext = nil`. D2's equivalence depends on that
    order.
  - The 2 new unit tests have never run.
- **D1.**
  - Read the two arms against old `:840-968` / `:1426-1510`, and `applyDifferenceAnswer` against `:903-950` /
    `:1459-1505`.
  - The deduplication is the one place where two textual hops became one line (one per path, as before).
  - The 2 new extension tests have never run. Run the suite after `--tests` (the page says so).
- **D2.**
  - The no-results path is now re-entrant one level deep (`finishPollCycle` → … → `finishPollCycle`, with the
    context already nil).
  - The `nil`-events arm looks unreachable and is preserved.
  - No harness test covers the empty-context end.
- **Q2.**
  - The gap wait's duration is read when the timer starts (the Impl's `let`), not when the operation is queued (the
    static).
  - A `gapWaitTimeout` of 0 would no longer take the batch branch: unreachable, since production passes 2.0 and the
    harness 0.05.
  - A batch/gap cross-pop would now assert: unreachable.
  - Read the rename diff with `--word-diff`; strings are untouched.
- **N1.**
  - Widening only; `public` members inside the now-internal Impl stay effectively internal (the API dump agrees).
  - Nothing outside the state manager reads the widened members today. Widening makes such reads possible, so a
    reviewer should check that nothing starts doing so.
- **N2.**
  - The moves are pure, rebuilt line for line by the script.
  - `private typealias SignalKitTimer` now exists in two files (`+BatchUpdates`, `+GapWait`).
  - The dispatch lines must match their labels (same bindings, same order).

## Remaining (for reviewers or the owner)

1. **`addOperation`'s `self.queue.async` is not converted** to a direct call with `assert(self.queue.isCurrent())`.
   Spec 3.2 asks for such conversions, and the owner rule allows one only with the assert and a caller list. N2's
   page offers the exact replacement. It is a decision, not a mechanical fix, so the checker left it.
   - Callers on the composed tree, all on the queue:
     - `AccountStateManager+BatchUpdates.swift:18` (timer on the queue);
     - `+FetchDifference.swift:60` (inside `deliverOn(queue)`) and `:67` (inside `handleResult`, reached through
       `queue.async`);
     - `+ProcessBatch.swift:59` (after `deliverOn(queue)`);
     - `AccountStateManager.swift:447` (`addUpdateGroups`' `queue.async`) and `:455`
       (`addReplayAsynchronouslyBuiltFinalState`' `queue.async`);
     - `:490` (`addCustomOperation`'s generator under `runOn(queue)`);
     - `:782` (`postponeStateBarrier`, from `runStateBarrier` and its `deliverOn(queue)` completion);
     - `:795` (`addPollCompletion`, which asserts `queue.isCurrent()`).
   - Pinned by `DifferenceCharacterizationTests.testSliceContinuationRunsBeforeGroupsPushedMidPoll` /
     `testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`.
   - **Ruled (controller, 2026-10-16):** done as task N3 after N2 (`task-N3.md`; the plan's ruling 1). The nine
     callers were re-checked on the composed tree of `8d988ffb25`.
2. **The barrier's second `deliverOn(self.queue)`** (`+StateBarrier.swift:34`, always inline) is kept: the move is
   verbatim.
3. **Nothing has run yet.** No Bazel build, no test run. 19 new unit tests have never executed. `run-make.sh test`
   after each task is the gate; a stall is a regression.
4. **Kept as documented, unchanged by this stage:**
   - Q5 (groups absorbed by a trailing gap wait are dropped; now visible in the type);
   - Q9's race and its AUTH_KEY_DUPLICATED half;
   - C1 (an unverified reset replay outside the queue);
   - Q6 (stateChanged/replayRejected have no harness trigger).
5. **Prose left for stage 6's docs pass** (strings stay by design):
   - test doc comments: `ChannelSyncCharacterizationTests`, `PollResultLossCharacterizationTests` and, at
     `162509cba2`, `DifferenceCharacterizationTests` (`pollDifference`); `PushCharacterizationTests` and
     `StoryUpdateEventTests` (`processEvents`);
   - `AccountIntermediateState.swift:961` (`processEvents`);
   - `DifferenceOutcome.swift:3`, "`fetchDifference` in AccountStateManager.swift": the runner is now in
     `+FetchDifference.swift`; the attempt is still in `AccountStateManager.swift`;
   - `addPollCompletion` / `removePollCompletion` keep their names; renaming them is a reviewer call (Q2's page).
6. **Execute on HEAD.** Applying the plan to `162509cba2`, or to whatever follows it, works as composed here. If
   another commit lands first, rerun `compose.sh` on it. Every anchor fails loudly: `apply_task.py` writes nothing
   on a miss, and every move script refuses an unexpected tree.

## Evidence (scratch, not part of the plan)

All under `/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/s4-plan/check/`:
- `compose.sh`: the composition driver;
- `snap-root/<ID>` and `snap-head2/<ID>`: the snapshots after each task;
- `tc/typecheck.py`, `tc-root.txt`, `tc-head.txt`, `tc-final.txt`: the typechecks;
- `apidump.py`, `apicmp.sh`, `negapi.sh`: the API dumps and their negative control;
- `hopsites.py`, `hopsites-root.txt`, `hops.py`: hop pairing and token counts;
- `linesets.py`: iteration and write lines;
- `publines.py`: the textual public lines;
- `pagegreps.py`, `pagegreps-root.txt`: every page grep, rerun on the composed snapshots, before and after each
  task;
- `fix_q2_json.py`, `fix_q2_json_2.py`: the two checker fixes.
