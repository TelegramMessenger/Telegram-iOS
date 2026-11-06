# Task Q2: The operation kinds take the spec's names; `gapWait` has no payload; `gapWaitTimeout` is an init parameter

## Goal

Spec section 3.1, second half:
- the operation kinds get the spec's names;
- the gap wait becomes its own kind with no payload;
- `AccountStateManager.gapWaitTimeout`, a mutable static that the harness overwrites in `setUp`, becomes an init
  parameter of the code that owns the gap-wait timer.

No behaviour change. Q5 stays: groups that arrive while the gap wait is last are absorbed and dropped exactly as
now. The type now makes that visible, since `gapWait` has nowhere to keep them.

### Mapping (every current case has a spec name; the collect has two)

| Current case (`AccountStateManagerOperationContent`) | New kind (`StateOperation`) | Payload |
| --- | --- | --- |
| `pollDifference(Int32, AccountFinalStateEvents)` | `fetchDifference` | kept: the id and the events the chain gathered (spec names no payload) |
| `collectUpdateGroups(groups, 0.0)` (`addUpdateGroups`) | `batchUpdates(groups)` | the groups; the timeout is gone (always 0) |
| `collectUpdateGroups(groups, gapWaitTimeout)` (`processUpdateGroups`' `.applyThenAwaitGap`) | `gapWait` | none: today's groups were written and merged into, never read |
| `processUpdateGroups([UpdateGroup])` | `processBatch` | kept |
| `custom(Int32, Signal<Void, NoError>)` | `custom` | kept |
| `pollCompletion(Int32, [MessageId], subscribers)` | `stateBarrier` | kept |
| `processEvents(Int32, AccountFinalStateEvents)` | `dispatchEvents` | kept |
| `replayAsynchronouslyBuiltFinalState(AccountFinalState, () -> Void)` | `replayPrebuilt` | kept |

The enum itself becomes `StateOperation`. Named after a kind, and renamed with it:
- the queue's pops: `popFetchDifference`, `popBatchUpdates`, `popGapWait`, `popProcessBatch`, `popStateBarrier`,
  `popDispatchEvents`, `popReplayPrebuilt` (`popCustom` keeps its name);
- `Impl`'s `insertProcessEvents` → `insertDispatchEvents`;
- `postponePollCompletionOperation` → `postponeStateBarrier`.

These keep their names:
- `addPollCompletion` / `removePollCompletion`, named after the public `pollStateUpdateCompletion()` they serve;
- `removeFinishedPoll`, `replaceOperations`, `addOperation`, `startFirstOperation`;
- the queue's kind-neutral methods (`insertEvents`, `absorbUpdateGroups`, the `…Barrier…` methods).

### Spec deviations

These follow the code:
- `fetchDifference` keeps its `(id, events)` payload: the events of a chain travel in the operation from slice to
  slice, and are delivered when the chain ends (the audit's Q1 fix).
- `processBatch`'s pop returns `Bool`: its groups' only reader was the gap wait's payload.
- The timer's owner is `AccountStateManager.Impl` (`operationTimer`), a private class built only by
  `AccountStateManager.init`. So the parameter is on both: `AccountStateManager.init(…, gapWaitTimeout: Double =
  AccountStateManager.defaultGapWaitTimeout)` and `Impl.init(queue:gapWaitTimeout:…)`, stored as Impl's
  `private let gapWaitTimeout`.
- The old static becomes `static let defaultGapWaitTimeout: Double = 2.0`, so `StateSyncFixtureTests` keeps checking
  production's value. `AccountStateManager.init` is internal (`:2112`, no `public`), so this is not a public API
  change.

## Today

At c8f03248d4, as Q1 leaves it.

- `AccountStateManager.swift:130-134` `static var gapWaitTimeout: Double = 2.0`, read once, `:1119`
  `addOperation(.collectUpdateGroups(groups, AccountStateManager.gapWaitTimeout), position: .last)`.
- `:1052-1071` one collect arm in `startFirstOperation`. It starts a timer of the entry's `timeout`. When the timer
  fires it pops the head, then:
  - `timeout == 0`: `addOperation(.processUpdateGroups(groups), .first)`;
  - otherwise: log `"timeout while waiting for updates"` and `replaceOperations(with: .pollDifference(…))`.
- `:506`, `:514` `addOperation(.collectUpdateGroups(groups, 0.0), position: .last)` (one site after Q1).
- `:2112-2121` `AccountStateManager.init(accountPeerId:…auxiliaryMethods:)`; `:419` `Impl.init(queue:…)`.
- `Tests/StateSync/StateSyncTestCase.swift:43-49`: `setUpWithError` saves the static, sets it to 0.05, and restores
  it in a teardown block. `StateSyncFixture.makeStateManager` (`:418`) and `ResetBackoffTeardownTests` (`:38`) are
  the only constructions in the tests; both therefore run with 0.05. `StateSyncFixtureTests.swift:45-48` asserts the
  static is 2.0 (a plain `XCTestCase`, so it sees production's value).
- `Sources/Account/AccountIntermediateState.swift:889-890`: `FollowUp.applyThenAwaitGap`'s doc names
  `collectUpdateGroups` and `gapWaitTimeout`.

## Earlier edits this task assumes

- **Q1, exactly as `tasks-Q.json` writes it:**
  - `Sources/State/Sync/StateOperationQueue.swift` with `enum AccountStateManagerOperationContent`, the pops
    `popPollDifference`, `popCollectUpdateGroups`, `popProcessUpdateGroups`, `popCustom`, `popProcessEvents`,
    `popPollCompletion`, `popReplayAsynchronouslyBuiltFinalState`, and `absorbUpdateGroups`'s and `replace`'s text;
  - in `AccountStateManager.swift`: `if self.operations.absorbUpdateGroups(groups) { … } else {
    self.addOperation(.collectUpdateGroups(groups, 0.0), position: .last) }`; the collect arm beginning
    `case let .collectUpdateGroups(_, timeout):` with `if let groups = strongSelf.operations.popCollectUpdateGroups()
    {`; and `if let groups = strongSelf.operations.popProcessUpdateGroups() {`;
  - Q1's test file.

  The JSON anchors of this task sit on that text, on `processUpdateGroups`' `.applyThenAwaitGap` line, on the
  `static var gapWaitTimeout` declaration, the `operationTimer` declaration, the first lines of `Impl.init` and of
  its body, the end of `AccountStateManager.init`'s parameter list, its `Impl(queue: queue,` call, and the harness
  lines named under Edits. Areas E and D change none of these.
- **E1, E2, D1, D2:** tolerated by identifier. `move_Q2.py` scans every Swift file of TelegramCore's Sources and
  Tests, so the kinds and methods are renamed wherever those tasks put them:
  - `AccountStateEventHub.swift`;
  - `ChannelResetCoordinator.swift`;
  - `DifferencePolicy.swift`;
  - their tests.

  Composition was checked with their drafts present at drafting time:
  - Q1 → E1 → E2 → D1 → D2 → Q2 applied cleanly (129 renames in 17 files), and the 24 changed Swift files parse;
  - Q1 → Q2 alone applied cleanly (124 renames in 14 files).

  The script refuses to run, writing nothing, in two cases; the checker then renames that site by hand:
  - a later draft declares something named like a case (`func processEvents`, ...);
  - a later draft reads `.pollDifference` etc. on another receiver.

  A `let`/`var` named like a case also stops the script. A bare token of a case name would be left alone, but the
  declaration check is deliberately conservative, so the checker renames such a local first. The refusal is
  intended, not a bug.

## Design

### `move_Q2.py` (the renames)

It classifies every character of each candidate file as code, comment or string. The scanner handles `//`, nested
`/* */`, `"…"`, raw `#"…"#`, multi-line `"""` literals, and `\( )` interpolation, whose contents are code. It renames:
- **Cases** (`pollDifference`, `processUpdateGroups`, `pollCompletion`, `processEvents`,
  `replayAsynchronouslyBuiltFinalState`): a code token `.old` that is an implicit member expression (after `case`,
  `let`, `var`, `return`, `(`, `,`, `=`, `:`, …) or is qualified by the enum's name; and `case old` inside the enum's
  declaration. A bare token of a case name (a local, a label) is not a case and is left alone.
- **Identifiers** (`AccountStateManagerOperationContent` → `StateOperation`, the five pops, `insertProcessEvents`,
  `postponePollCompletionOperation`): every code token.
- **Comments:** those names inside a backticked span only. **String literals are never touched**, so the
  `"pollDifference initial state …"` log lines stay byte-identical.

`collectUpdateGroups` / `popCollectUpdateGroups` are not renamed by the script: the split is semantic, and the JSON
does it after the script. The script's self-checks are listed in its docstring and run before anything is written:
- the new names are absent beforehand, and every old name is present;
- no foreign receiver or declaration uses a case name;
- after the renames, no code token of an old name is left;
- the enum declares exactly the expected cases;
- undoing every recorded rename restores each file byte for byte;
- the changed lines are exactly the lines that held a renamed token.

### The split (JSON, after the script)

```swift
enum StateOperation {
    case fetchDifference(Int32, AccountFinalStateEvents)
    case batchUpdates([UpdateGroup])
    case gapWait
    case processBatch([UpdateGroup])
    case custom(Int32, Signal<Void, NoError>)
    case stateBarrier(Int32, [MessageId], [(Int32, ([MessageId]) -> Void)])
    case dispatchEvents(Int32, AccountFinalStateEvents)
    case replayPrebuilt(AccountFinalState, () -> Void)
}
```

(each with its doc line; `gapWait`'s says it holds nothing and names Q5).

- **`addUpdateGroups`:** `self.addOperation(.batchUpdates(groups), position: .last)`.
- **`absorbUpdateGroups`:**
  - `case let .batchUpdates(currentGroups):` replaces the last entry with `.batchUpdates(currentGroups + groups)`,
    keeping `isRunning`, and returns true;
  - `case .gapWait: return true` changes nothing;
  - the six other kinds return false.

  `Impl` calls `startFirstOperation()` on true exactly as before.
- **`replace`:** drops `case .fetchDifference, .batchUpdates, .gapWait:`.
- **Pops:** `popBatchUpdates() -> [UpdateGroup]?`, `popGapWait() -> Bool` and `popProcessBatch() -> Bool`, each
  asserting on a mismatch as before.
- **`startFirstOperation`:** the collect arm becomes two arms with today's two branches:

```swift
case .batchUpdates:
    self.operationTimer?.invalidate()
    let operationTimer = SignalKitTimer(timeout: 0.0, repeat: false, completion: { [weak self] in
        if let strongSelf = self {
            if let groups = strongSelf.operations.popBatchUpdates() {
                strongSelf.addOperation(.processBatch(groups), position: .first)
                strongSelf.startFirstOperation()
            }
        }
    }, queue: self.queue)
    self.operationTimer = operationTimer
    operationTimer.start()
case .gapWait:
    self.operationTimer?.invalidate()
    let operationTimer = SignalKitTimer(timeout: self.gapWaitTimeout, repeat: false, completion: { [weak self] in
        if let strongSelf = self {
            if strongSelf.operations.popGapWait() {
                Logger.shared.log("AccountStateManager", "timeout while waiting for updates")
                strongSelf.replaceOperations(with: .fetchDifference(strongSelf.getNextId(), AccountFinalStateEvents()))
                strongSelf.startFirstOperation()
            }
        }
    }, queue: self.queue)
    self.operationTimer = operationTimer
    operationTimer.start()
```
- **`processBatch`' completion:** `if strongSelf.operations.popProcessBatch() {`, and the `.applyThenAwaitGap` arm
  becomes `strongSelf.addOperation(.gapWait, position: .last)`.
- **The timeout:** `static let defaultGapWaitTimeout: Double = 2.0` replaces the static var.
  - `AccountStateManager.init` gains a last parameter, `gapWaitTimeout: Double =
    AccountStateManager.defaultGapWaitTimeout`, and passes it to `Impl(queue: queue, gapWaitTimeout: gapWaitTimeout,
    …)`.
  - Impl stores `private let gapWaitTimeout: Double`, declared under `operationTimer`.
  - `Account.swift:1347` and `:1912` pass nothing, so the app keeps 2 s.
- `FollowUp.applyThenAwaitGap`'s doc now says `gapWait`.

### Why behaviour is identical

- **Which branch a collect takes.** Today a collect's branch is chosen by the timeout of the entry that started:
  - 0.0 for every entry `addUpdateGroups` creates; merging keeps the trailing entry's timeout;
  - the static's value for the one entry the `.applyThenAwaitGap` arm creates (0.05 in the harness, 2.0 in the app,
    never 0).

  So every 0.0-collect is a `batchUpdates` and every gap-wait collect is a `gapWait`. Each keeps its timer
  (`0.0` / the same value), its branch, its log line and its `startFirstOperation()`. The only reachable difference
  is that a `gapWaitTimeout` of 0 would no longer be processed as a batch, since the kind decides now. No caller
  passes 0.
- **When the duration is read.** Today the static was read at enqueue. Now Impl's `let`, which holds the same value
  for the manager's lifetime, is read when the timer starts. The harness used to set the static in `setUp`, before
  any manager existed, and restore it in teardown; it now passes the same 0.05 to the same constructions.
- **A gap wait's groups.** They were written at creation (the batch's own groups) and on every merge, and dropped
  without being read: the timer arm ignores them for `timeout != 0`, and `replace` drops a queued collect.
  `absorbUpdateGroups` still returns true for a trailing gap wait, so `addUpdateGroups` still calls
  `startFirstOperation()` instead of queuing a batch. The groups go nowhere, as before (Q5).
- **The pop's mismatch.** Today a collect timer popping any collect matched. Now a `batchUpdates` timer popping a
  `gapWait`, or the reverse, would assert. That state cannot be reached: the head the timer pops is the entry it
  started, and `absorbUpdateGroups` replaces only a `batchUpdates` with a `batchUpdates`. Nothing else replaces a
  head.
- **Warnings.** `processBatch`' pop returns `Bool` because its only `groups` reader went with the gap wait's
  payload. An unused `if let groups` would be an error under `-warnings-as-errors`.
- **Hops, ids, signals.** Unchanged: `queue.async` 20 → 20, `getNextId()` 13 → 13 in `AccountStateManager.swift`.
  `startFirstOperation()` goes 18 → 19 because the one arm with one call became two arms with one call each.
- **Public API and encodings.** Untouched: the sorted `public`/`open` lines of TelegramCore Sources are identical
  (11,650), and nothing persisted is involved.

## Edits

`move_Q2.py` (renames), then `tasks-Q.json` entry `Q2`: 17 production replacements and 15 test replacements, no new
files.

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_Q2.py . --dry-run
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_Q2.py .
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q2 --check   # ONLY after move_Q2.py: the anchors are post-rename text
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q2 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q2 --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

(The script renames production and test code together. With `--tests` applied but not `--prod`, the tree compiles
only after `--prod`, so there is no separate RED step.)

Production (after the script):
- `StateOperationQueue.swift`:
  - the enum block (the split, docs);
  - `absorbUpdateGroups` (doc and arms);
  - `replace`'s doc and its dropped kinds;
  - the collect pop → `popBatchUpdates` + `popGapWait`, and `popProcessBatch` → `Bool`.
- `AccountStateManager.swift`:
  - the static;
  - Impl's `gapWaitTimeout` property, its init parameter and assignment;
  - `addUpdateGroups`' batch;
  - the two timer arms;
  - `processBatch`' pop and its gap wait;
  - `AccountStateManager.init`'s parameter and its forwarding;
  - the doc D2 gives `currentIsUpdatingValue`: "set true when a pollDifference operation starts" names the kind in
    prose, which the script leaves, so the JSON renames it to `` `fetchDifference` `` (backticked, rewrapped within
    120 columns). Added by the cross-area check, since this stage writes that doc.
- `AccountIntermediateState.swift`: `applyThenAwaitGap`'s doc.

Tests (planned edits of the harness, which set the static until now):
- `StateSyncTestCase.setUpWithError`: the six lines that saved, set and restored the static go.
- `StateSyncFixture`:
  - `static let gapWaitTimeout: Double = 0.05` (documented as the harness's gap wait);
  - `makeStateManager` passes `gapWaitTimeout: StateSyncFixture.gapWaitTimeout`.
- `ResetBackoffTeardownTests` (the other direct construction): passes the same, so every harness manager still
  runs with 0.05. No gap wait runs in that test; it is passed for symmetry with `makeStateManager`.
- `StateSyncFixtureTests.testGapWaitDefaultsToTwoSeconds` asserts `AccountStateManager.defaultGapWaitTimeout ==
  2.0`, with a refreshed doc.
- `StateOperationQueueTests`:
  - `collect(_:timeout:)` → `updates(_:)`;
  - `describe` gets the two new kinds;
  - the merge test becomes `testUpdateGroupsJoinATrailingBatch`;
  - a new `testUpdateGroupsAreDroppedByATrailingGapWait`;
  - the replace and pop tests use `.batchUpdates` / `.gapWait` and pop both.
- `PushCharacterizationTests`' type doc: `` (`collectUpdateGroups` / `processBatch`) `` →
  `` (`batchUpdates` / `processBatch`) `` (added by the cross-area check: the script leaves `collectUpdateGroups`
  to this JSON, and this was the one backticked mention outside code; it is the same on `c8f03248d4` and
  `162509cba2`).

### Comments

The script also renames the backticked mentions in comments (`` `pollDifference` ``, `` `processEvents` ``, …), in
Sources and in test doc comments alike. Old names without backticks in prose, and in strings, stay; the script
prints them. Stage 6's docs pass refreshes those, as the stage-3 ruling on stale test comments says. At drafting
time they were:
- `ChannelSyncCharacterizationTests`, `PollResultLossCharacterizationTests`: `pollDifference`, once each;
- `PushCharacterizationTests`, `StoryUpdateEventTests`, `AccountIntermediateState.swift:961`: `processEvents`.

On the composed tree the script also prints `AccountStateManager.swift pollDifference x1 in comment` (D2's new doc of
`currentIsUpdatingValue`, which this task's JSON then renames) and, at `162509cba2`, one more prose `pollDifference`
in a `DifferenceCharacterizationTests` doc comment (pre-existing, left for stage 6). The string hits
(`DifferencePolicy.swift`'s `"pollDifference initial state"` log, `PushOrderingPinTests`' `processEvents`) stay by
design.

## Tests

`StateOperationQueueTests` after this task (the changed tests in full; the rest differ only by the renames):

```swift
/// `addUpdateGroups`: groups join a `batchUpdates` that is the last entry, running or not, after its own groups,
/// and the entry keeps `isRunning`; with anything else last, or nothing queued, nothing changes.
func testUpdateGroupsJoinATrailingBatch() {
    var queue = StateOperationQueue()
    XCTAssertFalse(queue.absorbUpdateGroups(self.groups([1])))
    XCTAssertTrue(queue.isEmpty)

    _ = queue.add(self.poll(1), at: .last)
    _ = queue.startHead()
    XCTAssertFalse(queue.absorbUpdateGroups(self.groups([101])))
    XCTAssertEqual(self.describe(queue), ["poll#1*"])
    _ = queue.add(self.updates([101]), at: .last)
    XCTAssertTrue(queue.absorbUpdateGroups(self.groups([102, 103])))
    XCTAssertEqual(self.describe(queue), ["poll#1*", "updates[101, 102, 103]"])

    var running = self.queue([self.updates([201])], headRunning: true)
    XCTAssertTrue(running.absorbUpdateGroups(self.groups([202])))
    XCTAssertEqual(self.describe(running), ["updates[201, 202]*"])

    var notLast = self.queue([self.updates([301]), self.custom(2)], headRunning: false)
    XCTAssertFalse(notLast.absorbUpdateGroups(self.groups([302])))
    XCTAssertEqual(self.describe(notLast), ["updates[301]", "custom#2"])
}

/// Q5, as the queue has it: groups pushed while a `gapWait` is the last entry, running or not, are taken and
/// dropped; the gap wait holds nothing, and nothing is queued for them.
func testUpdateGroupsAreDroppedByATrailingGapWait() {
    var queue = self.queue([.gapWait], headRunning: true)
    XCTAssertTrue(queue.absorbUpdateGroups(self.groups([101])))
    XCTAssertEqual(self.describe(queue), ["gapWait*"])

    var queued = self.queue([self.events(1), .gapWait], headRunning: true)
    XCTAssertTrue(queued.absorbUpdateGroups(self.groups([102, 103])))
    XCTAssertEqual(self.describe(queued), ["events#1*", "gapWait"])
}
```

```swift
/// `replaceOperations`: the running head stays; behind it the queued batches, the new poll, one barrier with every
/// queued barrier's message ids and subscribers under a new id, the replays, the event deliveries and the custom
/// operations, each in queue order; queued polls, `batchUpdates` and gap waits are dropped.
func testReplaceKeepsTheRunningHeadAndOrdersTheRest() {
    var queue = self.queue([
        self.poll(1),
        self.updates([101]),
        self.batch([102]),
        self.barrier(3, messageIds: [10], subscribers: [7]),
        self.replay(pts: 100),
        self.events(4),
        self.custom(5),
        self.batch([103]),
        self.poll(6),
        self.barrier(8, messageIds: [11], subscribers: [9]),
        self.events(12),
        self.replay(pts: 200),
        .gapWait
    ], headRunning: true)
    var nextIdCalls = 0
    queue.replace(with: self.poll(20), nextId: {
        nextIdCalls += 1
        return 21
    })
    XCTAssertEqual(nextIdCalls, 1)
    XCTAssertEqual(self.describe(queue), [
        "poll#1*",
        "batch[102]",
        "batch[103]",
        "poll#20",
        "barrier#21[10, 11][7, 9]",
        "replay@100",
        "replay@200",
        "events#4",
        "events#12",
        "custom#5"
    ])
}
```

```swift
/// Each completion pops the head and acts only when it is the operation it started. The poll's pop also pops a
/// head of another kind, and only reports it; the other pops assert on a mismatch, which a test cannot run.
func testCompletionPopsTheHeadThenChecksIt() {
    var queue = self.queue([
        self.poll(1),
        self.updates([101, 102]),
        .gapWait,
        self.batch([103]),
        self.custom(2),
        self.events(3),
        self.barrier(4, messageIds: [10], subscribers: [7]),
        self.replay(pts: 100),
        self.custom(5)
    ], headRunning: true)
    XCTAssertTrue(queue.popFetchDifference())
    XCTAssertEqual(queue.popBatchUpdates().map { self.pts($0) }, [101, 102])
    XCTAssertTrue(queue.popGapWait())
    XCTAssertTrue(queue.popProcessBatch())
    XCTAssertTrue(queue.popCustom(id: 2))
    XCTAssertTrue(queue.popDispatchEvents(id: 3))
    guard case let (messageIds, subscribers)? = queue.popStateBarrier(id: 4) else {
        return XCTFail("no barrier")
    }
    XCTAssertEqual(messageIds, [self.messageId(10)])
    XCTAssertEqual(subscribers.map { $0.0 }, [7])
    XCTAssertTrue(queue.popReplayPrebuilt())
    XCTAssertEqual(self.describe(queue), ["custom#5"])
    // A poll's completion finding another head: it is popped all the same.
    XCTAssertFalse(queue.popFetchDifference())
    XCTAssertTrue(queue.isEmpty)
}
```

End to end, Q5 stays pinned by `PushCharacterizationTests.testGroupsArrivingDuringGapWaitAreDropped`. The gap wait's
duration and getDifference are pinned by `testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait` and
`SeqContainerEdgeTests`, which now get their 0.05 s through the fixture.

Drafting check: the post-Q2 queue file and its test file were type-checked and run against stub types. A
differential driver ran c8f03248d4's array code against this task's `Impl` code over the queue, over 3000 seeds × 60
random steps. The old snapshot was normalised `collect@0.0` → `updates`, `collect@2.0` → `gapWait`. Contents, ids,
starts and deliveries were identical at every step, and all 13 tests passed.

## Expected count

**+1** over the count before this task:
- 518 → **519** if E and D add no tests;
- with their drafts as they stood when this was drafted, 524 → 525.

0 failures.

## Equivalence checks

Counts are matching lines (`git grep -nP … | wc -l`); "before" is the tree after Q1 only, checked on the drafted
result:

| Check | Before | After |
| --- | --- | --- |
| `git grep -nP '\.(pollDifference\|processUpdateGroups\|pollCompletion\|processEvents\|replayAsynchronouslyBuiltFinalState\|collectUpdateGroups)\b' -- submodules/TelegramCore` | 59 | 0 |
| `git grep -nP '\bAccountStateManagerOperationContent\b' -- submodules/TelegramCore` | 15 | 0 |
| `git grep -nP '\bpop(PollDifference\|CollectUpdateGroups\|ProcessUpdateGroups\|PollCompletion\|ProcessEvents\|ReplayAsynchronouslyBuiltFinalState)\b' -- submodules/TelegramCore` | 21 | 0 |
| `git grep -nP '\b(insertProcessEvents\|postponePollCompletionOperation)\b' -- submodules/TelegramCore` | 14 | 0 |
| `git grep -nP 'AccountStateManager\.gapWaitTimeout\b' -- submodules/TelegramCore` | 6 | 0 |
| `git grep -nP '"pollDifference initial state' -- submodules/TelegramCore` | 2 | 2: unchanged across this task, strings untouched (1 and 1 if D1 merged the two log lines) |
| `git grep -nP 'assertionFailure\(\)' -- submodules/TelegramCore/Sources/State/Sync/StateOperationQueue.swift` | 7 | 8 (`popGapWait`) |
| `git grep -nP 'entries\.removeFirst\(\)' -- submodules/TelegramCore/Sources/State/Sync/StateOperationQueue.swift` | 8 | 9 (`popGapWait`) |
| `git grep -nP 'startFirstOperation\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 18 | 19 (two timer arms) |
| `git grep -nP 'queue\.async' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 20 | 20 |
| `git grep -nP 'getNextId\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 13 | 13 |

(In this table `\|` is markdown escaping inside a cell: type a plain `|`.)

On the tree this task actually runs on (Q1 → E1 → E2 → D1 → D2 applied, measured by the cross-area check on
scratch copies of `c8f03248d4` and `162509cba2`), every row above gives the same numbers except: `insertProcessEvents`
/ `postponePollCompletionOperation` 12 → 0 (D2 removed `channelResetsEnded`'s call); `"pollDifference initial state`
1 → 1 in Sources (D1 merged the two log lines; at `162509cba2` a test doc comment quotes it too, 2 → 2); `queue.async`
in `AccountStateManager.swift` 11 → 11 (E1 moved nine to the hub). One more row: `git grep -nP 'collectUpdateGroups'
-- submodules/TelegramCore` gives 13 before and 0 after (the doc-comment replacement above included).

Read line by line:
1. The script's printed per-file counts against the table above. Its dry run must end in `verified`, and the real
   run in `OK`.
2. `git diff --word-diff` of the script's step. Every changed word is one of the listed renames; no string literal
   changed.
3. The two timer arms against the old one: same invalidate/start sequence, same `[weak self]` completion, the batch
   branch with `timeout: 0.0` and the gap-wait branch with `self.gapWaitTimeout`, each with its old body.
4. `absorbUpdateGroups` returns true for a trailing gap wait, and `addUpdateGroups` then calls
   `startFirstOperation()`, as the merge did.
5. Every harness construction passes `StateSyncFixture.gapWaitTimeout` (0.05), and nothing in the tests assigns a
   gap wait any more: `git grep -nP 'gapWaitTimeout\s*=' -- submodules/TelegramCore/Tests` matches the two
   assignments in `StateSyncTestCase.setUpWithError` before this task and nothing after it. The fixture's
   `static let gapWaitTimeout: Double = 0.05` does not match, because of its type annotation.

## Commit message

```
TelegramCore: the state operation kinds take the spec's names

AccountStateManagerOperationContent becomes StateOperation and its cases
the names of the state-sync design: fetchDifference, batchUpdates,
gapWait, processBatch, custom, stateBarrier, dispatchEvents and
replayPrebuilt. The collect with timeout 0 that addUpdateGroups queues is
batchUpdates; the collect with the gap-wait timeout is gapWait, which
carries nothing: the groups it absorbed were never read, and now the
type says so (Q5 stays as it is). The methods named after a kind follow
(the queue's pops, insertDispatchEvents, postponeStateBarrier). The
renames were made by identifier by move_Q2.py, strings untouched.

The gap wait's duration is no longer a static the harness overwrites:
AccountStateManager.init takes gapWaitTimeout (default
defaultGapWaitTimeout, 2 s) and hands it to the Impl that owns the timer;
the harness passes its 0.05 s through StateSyncFixture. No behaviour
change; one more queue test pins that a trailing gap wait drops pushed
groups.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
