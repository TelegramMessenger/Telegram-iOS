# State Sync Foundation Implementation Plan (stages 0-2)

The appendix holds the files as planned; after execution the tree is authoritative (the harness gained answerBeforeCallerContinues and the Q13 pins; flow 3 holds its answer; stage 1 removed the fixture's addIsContactUpdates argument).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Put TelegramCore's account state synchronization under an end-to-end characterization harness, delete its verified dead code, and split `AccountStateManagementUtils.swift` (6,440 lines) into one file per stage, without changing behaviour.

**Architecture:** The harness runs the real `AccountStateManager` over a temporary on-disk Postbox against a `ScriptedServer` (a fake `NetworkEngine`) through a real `Network` built by a new internal factory. Characterization tests pin today's behaviour, including known defects, before any code moves; the dead-code deletion and the file split are then mechanical, script-driven edits checked by those tests and by the full app build.

**Tech Stack:** Swift 6.4 compiler in Swift 5 language mode, SwiftSignalKit, Postbox, TelegramApi, MtProtoKit, XCTest (`ios_unit_test` on the simulator), Bazel via `Make.py`, Python 3 (stdlib) for the edit scripts.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md` (stages 0, 1, 2 of its section 5). Background and issue ids: `docs/state-sync-audit-2026-10.md`.

**Scope:** This plan covers stages 0-2 only. Stages 3-7 (typed seams, queue and replay restructuring, docs, bug fixes) get their own plans once this one has landed, because their exact code depends on the files this plan produces.

**Appendix:** every new file and script this plan creates is in `docs/superpowers/plans/2026-10-14-state-sync-foundation/` with its complete content. A step that says "copy" means copy that file byte for byte.

## Global Constraints

- Work only in the worktree `/Users/isaac/build/telegram/telegram-ios/.claude/worktrees/state-sync`, branch `refactor/state-sync`. Never push, never merge to master.
- No behaviour change in any task. The only production changes are `Network.makeForTesting` (new, internal) and `AccountStateManager.gapWaitTimeout` (a named constant for the literal `2.0`, default unchanged).
- TelegramCore is shared with Telegram-Mac: no UIKit/Display imports, no new availability-gated API, `AccountStateManager`'s public API unchanged, persisted encodings (`AuthorizedAccountState`, `ChannelState`) byte-identical.
- TelegramCore compiles with `-warnings-as-errors`: no unused bindings, no never-mutated `var`.
- `Queue.async`/`deliverOn` run inline when already on the target queue; nothing in this plan may replace such a call with a real dispatch.
- Avoid the Swift 6.4 miscompile shape (a local `let` closure with a `[weak x]` capture list that also captures a `var` and never escapes; CLAUDE.md).
- Build/test commands: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (TelegramCoreTests; baseline before this plan: 314 tests, 0 failures) and `... run-make.sh build` (full app, `--continueOnError`). A `swift build` of TelegramCore's SwiftPM package is NOT available as a Telegram-Mac proxy here: at baseline it fails to resolve the package graph (it expects Telegram-Mac's checkout layout), so do not try it.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Test cadence: Tasks 1-5 and 9 run the tests before their commit. Tasks 6-8 commit one dead-code group at a time and run the tests once per task, a deliberate relaxation of the spec's "every commit" for 28 mechanical, script-verified groups. When a task's run fails, find the group with `git bisect run bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` over that task's commits.

## Review Focus

1. **A test leaves a request in flight at teardown** (a held answer, or a `retryRequest` loop): the next test must still start clean. `tearDown` drops held requests and each fixture uses its own UUID directory; `ScriptedNetworkTests.testUnscriptedRequestIsHeldNotAnswered` exercises the held path (Task 1).
2. **An unscripted request** must show up as a held request, not as a retry storm or a crash: `testUnscriptedRequestIsHeldNotAnswered` (Task 1).
3. **The test-scaled gap wait leaking into production or other tests**: `StateSyncFixtureTests.testGapWaitDefaultsToTwoSeconds` pins the production value outside the harness base class (Task 1).
4. **Two pushes landing in one batch vs two**: tests that need one batch push while the head operation is held (`testResetInBatchCommitsButDropsEvents`, `testSliceContinuationRunsBeforeGroupsPushedMidPoll`); tests that need a push inside the gap wait push from the manager queue (`testGroupsArrivingDuringGapWaitAreDropped`) (Tasks 2, 3).
5. **A dead-code deletion that changes when events are dispatched**: the script keeps every field that takes part in `AccountFinalStateEvents.isEmpty`; the event-observing characterization tests (notifications, isUpdating timelines) must stay green after every group (Task 6).

## File Structure

| Path | Responsibility | Task |
| --- | --- | --- |
| `submodules/TelegramCore/Sources/Network/Network.swift` | + `Network.makeForTesting(engine:basePath:encryptionProvider:datacenterId:)` | 1 |
| `submodules/TelegramCore/Sources/State/AccountStateManager.swift` | + `AccountStateManager.gapWaitTimeout` | 1 |
| `submodules/TelegramCore/Tests/StateSync/ScriptedServer.swift` | fake engine: request log, scripted/held answers, pushes | 1 |
| `submodules/TelegramCore/Tests/StateSync/UnusedEncryptionProvider.swift` | the `EncryptionProvider` `MTContext` requires; traps if used | 1 |
| `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift` | temp Postbox + AccountManager, seeding, read-backs, manager construction, teardown | 1 |
| `submodules/TelegramCore/Tests/StateSync/StateSyncApi.swift` | `Api` value builders, request names, payload builder | 1 |
| `submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift` | base `XCTestCase`: server + network + manager + recorders, helpers | 1 |
| `submodules/TelegramCore/Tests/StateSync/ScriptedNetworkTests.swift` | harness smoke tests | 1 |
| `submodules/TelegramCore/Tests/StateSync/StateSyncFixtureTests.swift` | fixture smoke tests, gap-wait default | 1 |
| `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift` | flows 1a, 1b, 1c, 2, 3, 12, 14, 15 | 2 |
| `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift` | flows 4, 5, 6, 7 | 3 |
| `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift` | flows 8, 9, 10, 11 + control | 4 |
| `submodules/TelegramCore/Tests/StateSync/StateBarrierCharacterizationTests.swift` | flow 13 | 5 |
| `docs/state-sync-audit-2026-10.md` | + Q12 | 4 |
| six state-sync sources, `State/ChannelState.swift` deleted | dead code removed by `stage1_dead_code.py` | 6, 7, 8 |
| `Sources/State/AccountStateManagementUtils.swift` → `Sources/State/Sync/{SyncSnapshot,SyncSequencing,SyncDifference,UpdateInterpreter,SyncResolve,ChannelPolling,StateReplay}.swift` | the split, by `stage2_split.py` | 9 |

## How characterization tests work in this plan

Characterization tests describe what the code does today; they are expected to **pass on their first run**. They are not TDD tests of new behaviour. When one fails on its first run, one of three things is wrong: the harness, the test's reading of the current code, or a race in the test. Investigate with the production code open. Change an expected value only when the code confirms the observed value, and say so in the commit message (`flow N: expected X, code does Y because file:line`). Never change production code in Tasks 2-5. A test that cannot be made deterministic is reported, not weakened.

The tests use these harness facts (all from reading the code at 171825ce49):
- Every scripted answer reaches `Network` as `BoxedMessage(value)`; `value` must be exactly the function's result type (e.g. `Api.updates.Difference`), otherwise `Network.request` reports `500 TL_VERIFICATION_ERROR` and `retryRequest` re-sends forever.
- `ScriptedServer.on(name, answer)` is one-shot FIFO per name. Unscripted requests are held and listed in `server.unscripted`.
- `drainOperationQueue()` appends a no-op custom operation to the manager's queue and waits for it: a sync point that means "everything queued before has finished". It must not be used while the queue waits on a held request (it would time out), nor where a test observes how pushes merge into a trailing batch.
- Subscribe recorders before `reset()` (`makeStateManager()` does): `isUpdating` then records `[true]` first and one value per transition.

---

### Task 1: Harness: test-only Network, scripted server, fixture, base class

**Files:**
- Modify: `submodules/TelegramCore/Sources/Network/Network.swift` (append at end of file)
- Modify: `submodules/TelegramCore/Sources/State/AccountStateManager.swift:130` and `:1084`
- Create (copy from appendix): `submodules/TelegramCore/Tests/StateSync/{ScriptedServer,UnusedEncryptionProvider,StateSyncFixture,StateSyncApi,StateSyncTestCase,ScriptedNetworkTests,StateSyncFixtureTests}.swift`

**Interfaces:**
- Produces (production, internal): `extension Network { static func makeForTesting(engine: NetworkEngine, basePath: String, encryptionProvider: EncryptionProvider, datacenterId: Int = 2) -> Network }`; `extension AccountStateManager { static var gapWaitTimeout: Double }` (declared in the class body, default `2.0`).
- Produces (tests): `ScriptedServer` (`on(_:_:)`, `always(_:_:)`, `release(_:with:)`, `push(_:)`, `pushInline(_:)`, `pushSessionReset()`, `requests`, `requestNames`, `unscripted`, `heldNames`, `waitForRequest(_:count:timeout:)`, `waitForUpdateSink(timeout:)`, `flush()`, `dropHeld()`); `ScriptedAnswer` (`.result(Any)`, `.error(code:text:)`, `.hold`); `ScriptedRequest` (`index`, `name`, `payload`, `metadata`, `arguments`); `StateSyncFixture` (see its file); `SignalRecorder<Value>` (`values`, `wait(timeout:file:line:until:)`); `StateSyncApi` and `StateSyncRequestName`; `StateSyncTestCase` (`fixture`, `server`, `network`, `stateManager`, `isUpdating`, `notifications`, `significantUpdates`, `fixtureProfile`, `makeStateManager(shouldKeepOnlinePresence:)`, `state(pts:qts:date:seq:)`, `launchIdle(state:)`, `seedUserChat(_:)`, `seedChannel(_:pts:storedMessageId:)`, `messageId(_:_:)`, `incomingMessage(_:from:date:)`, `drainOperationQueue()`, `notifiedMessageIds()`, `waitForNotification(of:)`, `assertGetDifference(_:pts:date:qts:)`).

- [ ] **Step 1: Copy the harness test files**

```bash
cd /Users/isaac/build/telegram/telegram-ios/.claude/worktrees/state-sync
mkdir -p submodules/TelegramCore/Tests/StateSync
for f in ScriptedServer UnusedEncryptionProvider StateSyncFixture StateSyncApi StateSyncTestCase ScriptedNetworkTests StateSyncFixtureTests; do
  cp docs/superpowers/plans/2026-10-14-state-sync-foundation/$f.swift submodules/TelegramCore/Tests/StateSync/$f.swift
done
```

- [ ] **Step 2: Run the tests to verify they fail to compile**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: non-zero exit; the log shows `type 'Network' has no member 'makeForTesting'` and `type 'AccountStateManager' has no member 'gapWaitTimeout'`.

- [ ] **Step 3: Add `Network.makeForTesting` at the end of `Network.swift`**

Append exactly this at file scope, after the last line of `submodules/TelegramCore/Sources/Network/Network.swift`. It must live in this file: it calls the `fileprivate` init and the `private` `NetworkMainSessionDelegate`.

```swift
extension Network {
    /// A network carried by `engine` alone, for tests that script the server (`Tests/StateSync`).
    ///
    /// The `MTContext` is real but never connects: no keychain (nothing is read or persisted), no seed
    /// or backup addresses, no backup-address discovery, and no MTProto session is ever made on it,
    /// because the main session and every worker come from `engine`. Telemetry is off, so requests reach
    /// `engine` unwrapped. Construction itself touches no file and starts no connection; the only calls
    /// it makes on the main session are `setPaused(true)` and `setOnline(false)`, later, on the network's
    /// queue. Set `Logger.setSharedLogger` first: that pause is logged, and `Logger.shared` asserts
    /// when no logger is set.
    static func makeForTesting(engine: NetworkEngine, basePath: String, encryptionProvider: EncryptionProvider, datacenterId: Int = 2) -> Network {
        let context = MTContext(serialization: Serialization(), encryptionProvider: encryptionProvider, apiEnvironment: MTApiEnvironment(deviceModelName: nil), isTestingEnvironment: true, useTempAuthKeys: true)
        engine.activate()
        let connectionStatus = Promise<ConnectionStatus>(.waitingForNetwork)
        let mainSessionDelegate = NetworkMainSessionDelegate(connectionStatus: connectionStatus)
        let mainSession = engine.makeSession(datacenterId: datacenterId, role: .main, usageCalculationInfo: nil, delegate: mainSessionDelegate)
        return Network(
            queue: Queue(),
            datacenterId: datacenterId,
            context: context,
            engine: engine,
            switchingEngine: nil,
            engineFactory: nil,
            rustEngineDisabled: false,
            rustEngineWaitsForWebProxy: false,
            mainSession: mainSession,
            mainSessionDelegate: mainSessionDelegate,
            telemetry: nil,
            _connectionStatus: connectionStatus,
            basePath: basePath,
            appDataDisposable: EmptyDisposable,
            encryptionProvider: encryptionProvider,
            useRequestTimeoutTimers: false,
            useBetaFeatures: false,
            useExperimentalFeatures: false,
            baseTcpConnectionInterfaceFactory: nil,
            isAppExtension: false,
            initialWebProxyActive: false
        )
    }
}
```

- [ ] **Step 4: Name the gap wait in `AccountStateManager.swift`**

Replace line 130:

```swift
public final class AccountStateManager {
```

with:

```swift
public final class AccountStateManager {
    /// How long a pushed batch with a common pts/qts/seq hole waits before the getDifference that fills
    /// it (the `collectUpdateGroups` operation queued by `processUpdateGroups`). Any non-zero value keeps
    /// that branch; `Tests/StateSync` scales it down. Production: 2 s.
    static var gapWaitTimeout: Double = 2.0
    
```

and in `processUpdateGroups`' completion (line 1084 before the insertion above) replace

```swift
                                    strongSelf.addOperation(.collectUpdateGroups(groups, 2.0), position: .last)
```

with

```swift
                                    strongSelf.addOperation(.collectUpdateGroups(groups, AccountStateManager.gapWaitTimeout), position: .last)
```

Check that this was the only `2.0` collect: `grep -n "collectUpdateGroups(groups, " submodules/TelegramCore/Sources/State/AccountStateManager.swift` shows exactly one line with `gapWaitTimeout`.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0; `Executed 320 tests, with 0 failures` (314 existing + 3 `ScriptedNetworkTests` + 3 `StateSyncFixtureTests`). If the count differs, list the new test names from the log and reconcile before going on.

Compile status of the appendix: `ScriptedServer.swift`, `UnusedEncryptionProvider.swift` and `makeForTesting` were type-checked against the real modules during planning; `StateSyncFixture.swift`, `StateSyncApi.swift` (its Api builders were round-tripped at runtime, its plumbing was not compiled), `StateSyncTestCase.swift` and every test file have NOT been compiled. Compile errors in `Tests/StateSync` are therefore expected in this task (and in Tasks 2-5 for their own file): fix them in place, keep the code's intent, and list each fix in the commit message. The only production edits allowed remain Steps 3 and 4. A failing smoke test (as opposed to a compile error) is investigated like a characterization failure (see above), e.g. `testSeededAccountAndChannelReadBack`'s hole expectation `1...9` was derived from reading Postbox, not from a run.

- [ ] **Step 6: Commit**

```bash
git add submodules/TelegramCore/Sources/Network/Network.swift submodules/TelegramCore/Sources/State/AccountStateManager.swift submodules/TelegramCore/Tests/StateSync
git commit -m "TelegramCore: state-sync test harness (scripted server over a real Network and Postbox)

Network.makeForTesting builds a real Network over any NetworkEngine; the
gap wait of a pushed batch with a pts/qts/seq hole is now the named
AccountStateManager.gapWaitTimeout (still 2 s). Tests/StateSync adds a
fake engine that logs and answers requests from a script, a temporary
Postbox/AccountManager fixture and a base test case.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 2: Characterization of getDifference cycles

**Files:**
- Create (copy from appendix): `submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift`

**Interfaces:**
- Consumes: everything `StateSyncTestCase`, `StateSyncApi`, `ScriptedServer` produce (Task 1), plus the internal `AccountStateManager.addCustomOperation(_:)`, `standalonePollDifference()`, `significantStateUpdateCompleted`.
- Produces: `DifferenceCharacterizationTests` (flows 1a, 1b, 1c, 2, 3/Q1, 14, 15/Q8) and `NotificationExtensionPollCharacterizationTests` (flow 12).

- [ ] **Step 1: Copy the test file**

```bash
cp docs/superpowers/plans/2026-10-14-state-sync-foundation/DifferenceCharacterizationTests.swift submodules/TelegramCore/Tests/StateSync/
```

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 328 tests, with 0 failures`. Each test is expected to pass on its first run; see "How characterization tests work" above for what a failure means. Notes for investigation:
- `testDifferenceTooLongResetsAccountAndStaysUpdating` relies on `messages.getDialogs` and `messages.getPinnedDialogs` being the only requests of the reset with empty answers (`FetchChatList.swift:240-292`, `Holes.swift:194-232`).
- `testSliceContinuationRunsBeforeGroupsPushedMidPoll` is the ordering contract of spec section 3. If it sees three getDifference requests, do NOT adjust it: that would mean the continuation is queued behind the push, which contradicts `Queue.swift:60-66`; report it.

- [ ] **Step 3: Commit**

```bash
git add submodules/TelegramCore/Tests/StateSync/DifferenceCharacterizationTests.swift
git commit -m "TelegramCore: characterize getDifference cycles (launch, slices, getState bootstrap, tooLong, ordering, extension poll)

Pins current behaviour, including Q1 (isUpdating stays true after a
differenceTooLong reset) and Q8 (addUpdates before reset() is dropped);
ids from docs/state-sync-audit-2026-10.md.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 3: Characterization of pushed update batches

**Files:**
- Create (copy from appendix): `submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift`

**Interfaces:**
- Consumes: Task 1 (`ScriptedServer.pushInline`, `pushSessionReset`, `StateSyncApi.updates`, `updateShortMessage`, `updatesCombined`, `updateNewEncryptedMessage`, `updateUserTyping`).
- Produces: `PushCharacterizationTests` (flows 4, 5/Q5, 6/G2 qts and seq, 7/Q4).

- [ ] **Step 1: Copy the test file**

```bash
cp docs/superpowers/plans/2026-10-14-state-sync-foundation/PushCharacterizationTests.swift submodules/TelegramCore/Tests/StateSync/
```

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 334 tests, with 0 failures`. Notes for investigation:
- `testGroupsArrivingDuringGapWaitAreDropped` depends on the notification for the prefix being delivered on the manager's queue while the gap-wait operation is the last one queued (`AccountStateManager.swift:1078-1085, 1260-1263`). It asserts `pushedIntoGap` first; if that is false the trigger never fired, which is a harness problem, not a behaviour change.
- The isUpdating timelines `[true, false, true, false]` are the launch poll and the poll after the gap; a different count means an extra or missing getDifference, compare with the request log.

- [ ] **Step 3: Commit**

```bash
git add submodules/TelegramCore/Tests/StateSync/PushCharacterizationTests.swift
git commit -m "TelegramCore: characterize pushed update batches (in order, pts hole, gap wait, qts/seq duplicates, reset in batch)

Pins current behaviour, including Q5 (groups arriving during the gap
wait are dropped), G2 (qts duplicate and in-order updatesCombined are
holes) and Q4 (a reset in the batch drops its events).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 4: Characterization of channel sync; record Q12

**Files:**
- Create (copy from appendix): `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`
- Modify: `docs/state-sync-audit-2026-10.md` (section 9, "Low" table)

**Interfaces:**
- Consumes: Task 1, plus the internal free function `pollChannelOnce(accountPeerId:postbox:network:peerId:stateManager:delayCompletion:)` (AccountStateManagementUtils.swift:3152).
- Produces: `ChannelSyncCharacterizationTests` (control, flows 8, 9/G1, 10/C1 shape + Q12, 11/C2).

- [ ] **Step 1: Copy the test file**

```bash
cp docs/superpowers/plans/2026-10-14-state-sync-foundation/ChannelSyncCharacterizationTests.swift submodules/TelegramCore/Tests/StateSync/
```

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 339 tests, with 0 failures`. Notes for investigation:
- `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` contains the first run of Q12, a defect found while planning and not yet confirmed by execution: after the async channel reset is replayed, `checkChannelOperationsCompletion` calls `insertProcessEvents` but never `startFirstOperation` (AccountStateManager.swift:780-794 with 615-634 and 497-513). If the assertion `barrier.values.isEmpty` fails, Q12 does not exist as described. Read those lines, find out why the queue ran, replace the Q12 part of the test by an assertion of what actually happens, and skip Step 3.
- The expected ChannelState after the reset (`pts == invalidatedPts == 60`, `synchronizedUntilMessageId == 15`) comes from `resetChannels` (AccountStateManagementUtils.swift:3349-3437); if it differs, confirm against that code before changing the expectation.

- [ ] **Step 3: Record Q12 in the audit**

In `docs/state-sync-audit-2026-10.md`, section 9, add this row as the first row of the "Low" table (right after its header separator line):

```markdown
| Q12 | After an async channel reset is replayed, its events (and the difference's, which were moved into the reset context) are inserted at the head of an idle queue without starting it: nothing runs until the second later push (the first appends an unstarted batch, the merge path of the second starts the queue), an `addOperation(.first)` or `reset()`. Every operation queued meanwhile waits too. Found while planning stage 0; pinned by `ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference`. | M:780-794, 615-634, 497-513 |
```

- [ ] **Step 4: Commit**

```bash
git add submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift docs/state-sync-audit-2026-10.md
git commit -m "TelegramCore: characterize channel sync (gap poll, unknown state, reset during getDifference, view poll)

Pins current behaviour, including G1 (no poll for a channel without
state), C2 (a view poll drops the reply target it fetched) and the new
Q12 (the async channel reset's events stall an idle operation queue).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 5: Characterization of the state barrier

**Files:**
- Create (copy from appendix): `submodules/TelegramCore/Tests/StateSync/StateBarrierCharacterizationTests.swift`

**Interfaces:**
- Consumes: Task 1, `AccountStateManager.pollStateUpdateCompletion()` (public).
- Produces: `StateBarrierCharacterizationTests` (flow 13 A and B).

- [ ] **Step 1: Copy the test file**

```bash
cp docs/superpowers/plans/2026-10-14-state-sync-foundation/StateBarrierCharacterizationTests.swift submodules/TelegramCore/Tests/StateSync/
```

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 341 tests, with 0 failures`.

- [ ] **Step 3: Full build (end of stage 0)**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build`
Expected: exit 0 and no `error:` lines (Task 1 changed `Network.swift` and `AccountStateManager.swift`, which every TelegramCore client compiles against).

- [ ] **Step 4: Commit**

```bash
git add submodules/TelegramCore/Tests/StateSync/StateBarrierCharacterizationTests.swift
git commit -m "TelegramCore: characterize the help.test state barrier

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 6: Dead code in AccountStateManager.swift

The script `stage1_dead_code.py` holds every deletion of the audit's section 10 as exact text replacements with expected occurrence counts; it writes nothing if any count is off. `--only GROUP` applies one group. Each group is one commit. It was verified against 171825ce49 plus Task 1's one-line change (scratch run, every group applied alone in this plan's order, then `--check-gone` passed); it has not been compiled.

**Files:**
- Modify: `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

**Interfaces:**
- Consumes: `docs/superpowers/plans/2026-10-14-state-sync-foundation/stage1_dead_code.py`.
- Produces: no new symbols. Removed from `AccountStateManager.Impl`: `operationDisposable`, `appliedMaxMessageIdPromise`/`appliedMaxMessageIdDisposable`, `ChannelOperationsContext.associatedDifferenceId`, `transformOutgoingMessageMedia`, `delayNotificatonsUntil` (the Impl's `Atomic`, its swap and `getDelayNotificatonsUntil()` only).

- [ ] **Step 1: Apply the groups, one commit each**

For each GROUP in this order: `ptsTotalLimit operationDisposable maxMessageId associatedDifferenceId transformOutgoingMessageMedia delay standaloneReplayMap`, run

```bash
python3 docs/superpowers/plans/2026-10-14-state-sync-foundation/stage1_dead_code.py . --only GROUP
git diff --stat
git commit -am "TelegramCore: remove dead state-sync code (GROUP)

See docs/state-sync-audit-2026-10.md section 10.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

replacing GROUP each time. The script must print `applied N edits`; on `FAIL` it wrote nothing: read the reported text, compare with the file, and stop to report rather than editing by hand. Before each commit read `git diff` and confirm that only deletions (and, for `ptsTotalLimit` and `maxMessageId`, the rewrites described in the script's comment) appear.

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 341 tests, with 0 failures`. A compile error under `-warnings-as-errors` (e.g. an unused binding) points to one group: fix it in a new commit that names the group, with the smallest edit that keeps behaviour.

### Task 7: Dead code in AccountStateManagementUtils.swift

**Files:**
- Modify: `submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift`

**Interfaces:**
- Consumes: `stage1_dead_code.py`.
- Produces: no new symbols. Removed: `associatedStoredStories` (both overloads; callers pass `[:]`), `missingPeers`, `syncAttachMenuBots`, `clearHolesFromPreviousStateForChannelMessagesWithPts` and its commented-out consumer, `assert(true)` blocks, `previousReactions`, the `let _ = pts` of `ResetForumTopic`, duplicated loops, re-sorts, identical if/else, commented-out loggers.

- [ ] **Step 1: Apply the groups, one commit each**

Same procedure as Task 6, Step 1, for: `storedStories duplicatedLoops resort missingPeers identicalIfElse commentedLoggers syncAttachMenuBots holes assertTrue previousReactions resetForumTopicPts`.

- [ ] **Step 2: Run the tests**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 341 tests, with 0 failures`.

### Task 8: Dead code across files

**Files:**
- Modify: `submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift`, `submodules/TelegramCore/Sources/State/AccountStateManager.swift`, `submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift`, `submodules/TelegramCore/Sources/Account/Account.swift`, `submodules/TelegramCore/Sources/State/UpdateMessageService.swift`, `submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift`
- Delete: `submodules/TelegramCore/Sources/State/ChannelState.swift`

**Interfaces:**
- Consumes: `stage1_dead_code.py`.
- Produces: `AccountStateManager.init` loses its `addIsContactUpdates:` parameter (internal init; both construction sites in `Account.swift` and the harness fixture are updated by group `isContact`). `AccountFinalState` loses `missingUpdatesFromChannels`. Removed operations: `ReadGroupFeedInbox`, `UpdateMessageForwardsCount`, `UpdateIsContact`. Kept on purpose: the `UpdateAttachMenuBots` operation (an `AddMessages` batching barrier), `AccountFinalStateEvents.delayNotificatonsUntil` and `updatedMaxMessageId` (they take part in `isEmpty`), `pollStateUpdateCompletion`'s `[MessageId]`, `reactionNotifications`, `InvalidatedChannel.pts`.

- [ ] **Step 1: Apply the groups, one commit each**

Same procedure as Task 6, Step 1, for: `missingUpdatesFromChannels readGroupFeedInbox forwardsCount isContact dismissedWebView cloudReadStates referencedStoryIds addedSecretMessageIds groupsCount channelStateFile`. For `channelStateFile` the script deletes the file: commit with `git add -A submodules/TelegramCore/Sources/State/ChannelState.swift` before `git commit -am`.

- [ ] **Step 2: Check that every removed symbol is gone**

Run: `python3 docs/superpowers/plans/2026-10-14-state-sync-foundation/stage1_dead_code.py . --check-gone`
Expected: `all removed symbols are gone`.

- [ ] **Step 3: Run the tests and the full build**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 341 tests, with 0 failures`.
Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build`
Expected: exit 0 and no `error:` lines (the app target also compiles `Account.swift`'s other construction site and every TelegramCore client).

### Task 9: Split AccountStateManagementUtils.swift into State/Sync/

`stage2_split.py` moves every top-level declaration verbatim, in original relative order, to the file its name maps to, and removes `private` from exactly four declarations that gain callers in another file (`finalStateWithUpdates`, `pollChannel`, `resolveAssociatedMessages`, `resolveMissingPeerChatInfos`; it stops if the computed set differs). It checks that the multiset of non-blank, non-import lines is unchanged and that no promoted name is declared elsewhere in TelegramCore. `reactionGeneratedEvent` goes to `StateReplay.swift` (its only caller); `SyncChannelRecovery.swift` is not created here (that code is the tail of `finalStateWithUpdatesAndServerTime` until the stage-3 plan extracts it).

**Files:**
- Delete: `submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift`
- Create (by script): `submodules/TelegramCore/Sources/State/Sync/{SyncSnapshot,SyncSequencing,SyncDifference,UpdateInterpreter,SyncResolve,ChannelPolling,StateReplay}.swift`
- Modify: `submodules/TelegramCore/Sources/State/ManagedSynchronizeChatInputStateOperations.swift:306`, `CLAUDE.md:1193`, `docs/richtext-composer.md:468`

**Interfaces:**
- Consumes: `docs/superpowers/plans/2026-10-14-state-sync-foundation/stage2_split.py`.
- Produces: the seven files above. Every declaration keeps its name and signature; the four promoted functions become internal. Later plans refer to these file names.

- [ ] **Step 1: Dry run**

Run: `python3 docs/superpowers/plans/2026-10-14-state-sync-foundation/stage2_split.py . --dry-run`
Expected: a per-file report (46 declarations; SyncSnapshot ≈494, SyncSequencing ≈131, SyncDifference ≈83, UpdateInterpreter ≈1369, SyncResolve ≈998, ChannelPolling ≈620, StateReplay ≈2631 lines after Tasks 6-8) and the promotion set, with no `FAIL`.

- [ ] **Step 2: Split**

Run: `python3 docs/superpowers/plans/2026-10-14-state-sync-foundation/stage2_split.py .`
Expected: the seven files written under `submodules/TelegramCore/Sources/State/Sync/`, the original deleted, all checks passed.

- [ ] **Step 3: Update the three prose references**

In each of these three places replace the single word `AccountStateManagementUtils` by `UpdateInterpreter` (the code they describe is now in `Sync/UpdateInterpreter.swift`):
- `submodules/TelegramCore/Sources/State/ManagedSynchronizeChatInputStateOperations.swift:306`: `(AccountStateManagementUtils draft` → `(UpdateInterpreter draft`
- `CLAUDE.md:1193`: ``and `AccountStateManagementUtils` turns it`` → ``and `UpdateInterpreter` turns it``
- `docs/richtext-composer.md:468`: ``(`AccountStateManagementUtils` ignores`` → ``(`UpdateInterpreter` ignores``

Then `git grep -n AccountStateManagementUtils -- ':!docs/state-sync-audit-2026-10.md' ':!docs/superpowers'` must print nothing.

- [ ] **Step 4: Review the move**

The script's line-multiset check already proved the move is exact; this step confirms the promotions.

Run: `git add -A submodules/TelegramCore/Sources/State && git diff --cached -M --stat`
Expected: `AccountStateManagementUtils.swift` deleted, seven files under `State/Sync/` added, no other source file touched.
Run: `grep -nE '^(private |fileprivate )?func (finalStateWithUpdates|pollChannel|resolveAssociatedMessages|resolveMissingPeerChatInfos)\(' submodules/TelegramCore/Sources/State/Sync/*.swift`
Expected: exactly four lines, none starting with `private`/`fileprivate` after the file name (`UpdateInterpreter.swift: func finalStateWithUpdates(`, `ChannelPolling.swift: func pollChannel(`, `SyncResolve.swift: func resolveAssociatedMessages(`, `SyncResolve.swift: func resolveMissingPeerChatInfos(`).
For a human reader, `git show -M --color-moved=dimmed-zebra HEAD` in a terminal shows moved blocks dimmed.

- [ ] **Step 5: Run the tests and the full build**

Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`
Expected: exit 0, `Executed 341 tests, with 0 failures`.
Run: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build`
Expected: exit 0, no `error:` lines. A `cannot find 'X' in scope` means one more declaration needed promotion: remove its `private` only, and say so in the commit message.

- [ ] **Step 6: Commit**

```bash
git add -A submodules/TelegramCore/Sources/State CLAUDE.md docs/richtext-composer.md
git commit -m "TelegramCore: split AccountStateManagementUtils.swift into State/Sync/ by stage

A pure move (stage2_split.py): snapshot, sequencing, difference,
update interpreter, resolve stages, channel polling, replay. Only change
besides moving: finalStateWithUpdates, pollChannel,
resolveAssociatedMessages and resolveMissingPeerChatInfos lose \`private\`
because their callers are now in other files. Review with
git show -M --color-moved=dimmed-zebra.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

### Task 10: Stage gate (controller)

Not an implementer task: the controller runs it after Task 9.

- [ ] **Step 1: Equivalence review** with a workflow of at most five agents, each owning a slice of `git diff 6de76d061d..HEAD -- submodules/TelegramCore/Sources` (Network factory + gap constant; Task 6; Task 7; Task 8; Task 9), each told to refute "this diff changes no observable behaviour", looking at queue hops, Signal semantics, optional-valued dictionary writes, iteration order, error paths, and `AccountFinalStateEvents.isEmpty`. Verify every finding before acting on it.
- [ ] **Step 2: Report** to the owner: commits, test counts, build result, review findings, Q12 status, and the inputs the stage-3 plan needs (file names, line counts, anything surprising found while executing).
