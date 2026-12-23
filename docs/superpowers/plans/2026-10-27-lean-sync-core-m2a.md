# Lean Sync Core M2a: the Account Domain Runs Through the Core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** With the Debug Settings flag `useLeanSyncCore` on, every operation `AccountStateManager`'s queue runs today
(pushes, the gap wait, getDifference, the `differenceTooLong` reset, event delivery, the barrier, custom operations,
view-poll replays) is decided by the Lean `step` and performed by a Swift host, with today's behaviour; every existing
gate passes with the flag on and with it off; the M1b theorems hold about the new `step`.

**Architecture:** `SyncCore/Account/` grows to today's whole operation queue: event deliveries, custom operations, the
barrier and prebuilt replays become queue entries placed by `StateOperationQueue`'s rules, and the poll gains the read
of its inputs, `pts_total_limit`, the reset and the channel-reset wait. A monomorphic `SyncCore/Account/Host.lean`
(`H := Handle`) crosses the bindings, which learn types applied to the handle. `Sources/State/Core/SyncCoreHost.swift`
feeds inputs to `step` one at a time on the manager's queue and performs its effects with today's code: the
interpretation, channel recovery and replay of a batch (from the core's sequencing), `applyDifferenceAnswer`,
`_internal_resetAccountState`, `ChannelResetCoordinator`, `AccountStateEventHub`. `AccountStateManager` keeps its API
and forwards to the host when the flag is on; the old path is untouched.

**Tech Stack:** Lean v4.34.1 (core tactics only), the M0/M1 Bazel rules and bindings generator, Swift 6.4 /
SwiftSignalKit / Postbox in TelegramCore, XCTest in `TelegramCoreTests`.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (sections 4, 5, 6.1, 6.7, 7, 8, 9, 12 "M2"; owner
decisions 3–6). The behaviour reproduced is the map's (`docs/state-sync.md`: "Ingress and the operation queue", "The
push path", "The poll path", "`ChannelResetCoordinator`"), cited by section name, invariant number and pinning test.
M1b's plan (`2026-10-26-lean-sync-core-m1b.md`) built the machine this plan extends.

## Scope and the decisions this plan makes

Section 13 leaves the Lean types, the host's loop and the proof engineering to the builder. These are the calls, for
the owner to check before execution:

1. **M2 is two plans.** M2a (this one) turns the account domain on behind the Debug Settings flag, in DEBUG builds,
   with every gate run both ways. M2b holds what must be true before the flag goes on for testers (owner decisions 3
   and 4): the world reaches the reset (holes in the store model, `pts_total_limit`), a second writer on the store (the
   notification extension, then `storeChanged` and guard rejections become reachable) and the legacy inputs, with the
   safety theorems re-proved there and `extension_never_resets`; the extension on its own core; the server-controlled
   key; the input recorder (section 9); release, `-Osize` and device builds; the size and start-up budget on device;
   Telegram-Mac's SwiftPM build; the CI gate for the world proofs. M2 lands on master after M2b (owner decision 6).
2. **The host runs on the manager's queue, with Signals.** Section 9 sketches an `AsyncStream` inbox and async effects
   through a Signal bridge. TelegramCore has no Swift concurrency today, `Signal.get()` returns on the first `next`
   (it would hang on `_internal_resetAccountState`, a `Signal<Never, NoError>`), and every effect body here is
   today's Signal code. The host keeps an array inbox drained on `Queue(name: "AccountStateManager")`, so `step` calls
   never overlap, Lean objects stay on one thread, and today's inline `Queue.async` semantics (`pushInline`,
   `State/CLAUDE.md`) carry over. Async effect bodies come with the phases that rewrite them (M3 on).
3. **The whole queue, as today.** Event deliveries are queue entries again (M1b emitted them at once), placed by
   `insertEvents` and moved by `replace`, so Q4-order is reproduced (`testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued`)
   and a batch's events still wait behind the poll it forces. `custom`, `stateBarrier` and `replayPrebuilt` are
   entries with `StateOperationQueue`'s placement, including Q7 (the barrier probes only when alone).
4. **A poll reads before it asks.** Each poll attempt (not each retry) starts with `readPollInputs`: the host reads,
   in one transaction as `fetchAndApplyDifference(.mainApp)` does, the stored state, `currentPtsTotalLimit`, the
   `ios_disable_parallel_channel_reset_v2` key and the invalidated channels (handing those to the coordinator), and the
   core polls from the state read. The limit rides in the request, so retries resend it. Batches are sequenced against
   the core's projection (`stored`) and guarded by it; the host sends `storeChanged` with the stored state when
   `shouldKeepOnlinePresence` turns true (the app came to the foreground), so the notification extension's writes do
   not make the next push look like a gap.
5. **Sequencing in Lean, interpretation in Swift.** The batch plan lists, besides the sequenced updates and state, the
   chats-and-users to merge (one per applied span or container, then every date group: `finalStateWithUpdateGroups`'
   merges, in its order), the earliest date group's date (`updatesDate`) and the pushed groups themselves (the
   snapshot's input, and the source of the synthetic `updateChannelPts` updates). The executor merges, writes the
   plan's state once, and calls `finalStateWithUpdates` with the plan's updates, so the replay's operation log has the
   same content operations in the same order (the state writes collapse into `StateAdvance`, which keeps the last).
   `finalStateWithUpdates` gets `shouldPoll: false, missingUpdates: false`; the executor reports
   `AccountFinalState.shouldPoll` (a channel answered CHANNEL_PRIVATE, or a reference stage failed) as `forcesPoll`
   and `discard` as `discarded`, and the core folds them into its own follow-up (invariant 24's precedence).
6. **Legacy effects, by their completions.** A difference plan is executed by `applyDifferenceAnswer` (both guards:
   the snapshot against the request's state, then `ReplayRejection.verify`); the reset by `_internal_resetAccountState`
   after `waitBeforeReset n`, whose length the host takes from `AccountStateManager.consecutiveResetDelay(n)` (tests
   replace that static); the channel resets by `ChannelResetCoordinator` unchanged: at every chain end the core emits
   `endChain`, the host calls `endDifferenceChain(events:)` and answers `chainEnded taken`, and a taken chain keeps
   `catchingUp` until `channelResetsEnded`, which may arrive before `chainEnded` (the coordinator ends a context with
   nothing pending synchronously). A rejection's found state is read in the replay's own transaction
   (`applyReplay` returns only nil).
7. **What crosses.** The core reads spans, `isWebPage`, the groups' sequence fields and the answers' kinds and
   states; content crosses as handles to immutable boxes. Updates other than `updateWebPage` are classified `.other`
   and a difference's message and update records are left empty (the plan's `sources` carry the raw answer): no row of
   `step` reads them. M5 classifies keys when history moves in.
8. **The core owns retries.** The host sends `requestDifference` and `updates.getState` without `retryRequest`;
   every `MTRpcError` crosses as `definite code text`, so AUTH_KEY_DUPLICATED ends the cycle (406) and everything else
   backs off `min(5000, 200 · n)` ms, as `retryRequest` does today. Flood waits stay below the signal.
9. **Nothing before the first `reset()`.** On the core path the host feeds no input before the first `reset()`, so a
   direct `addUpdateGroups` before it is dropped like `addUpdates` already is (Q8); the launch's poll covers it.
10. **The world in M2a.** One writer, no `pts_total_limit` (so no `differenceTooLong`), no legacy inputs, no channel
    resets. It performs the new effects the account path emits (`readPollInputs` from the store, `dispatch`,
    `endChain` not taken), and every M1b theorem is re-proved about the new `step`: safety with no `sorry`, liveness
    re-proved or listed in `Proofs/Trailing.txt` with its gaps (owner decision 4). The rows the world cannot reach yet
    are checked by `#guard`s and by the Swift suites on the core target.
11. **The flag.** `StateSyncDebugSettings.useLeanSyncCore` (Debug Settings ▸ "Lean sync core", DEBUG builds only),
    read by `accountWithId` in the transaction that already reads the app configuration, passed down as
    `AccountStateManager.init(…, useLeanSyncCore:)`; fixed for a manager's life, so a flip takes a relaunch (section
    12's flip-between-launches). Tests choose with `LEAN_SYNC_CORE=1`, set by a second test target.
12. **The M0 skeleton leaves the bindings.** `SyncCore.Input`, `SyncCore.Effect`, `SyncCore.Core`, `initialCore`,
    `step` and `Smoke`'s `describe`/`describeAll` are removed with their tests; `Handle` and `classify` stay.
13. **One red window.** Task 2 changes the machine and its structural lemmas (`SyncCoreProofsCheck` runs on every app
    build, so they move together); the world's proofs (`ModelProofsCheck`, testonly) are re-done in Task 3.
    `ModelProofsTest` is red from Task 2's commit to Task 3's and nowhere else; Task 2's gate excludes it.

## Global Constraints

- Lean v4.34.1 for everything that runs Lean (`lean-toolchain`, `MODULE.bazel`); elan's default is never used.
- `SyncCore/` modules follow the linked-module rules: total functions only (no `partial`; `termination_by` where
  recursion is not structural), no `IO`, no `Float`, no module `initialize`, no `sorry`, imports only `Init`,
  `Std.Data.HashMap*`, `Std.Data.HashSet*` and `SyncCore` (enforced by `lean_build.py`).
- `Model/` is never linked into the app; it follows the same rules and may import `SyncCore`.
- Proof-friendly code: small named functions, structures with named fields for results (no tuple-destructuring
  `let`); the only pair is `Host.step`'s result, which the bindings' in-place rule needs.
- Proofs use only `propext`, `Classical.choice`, `Quot.sound`; no `native_decide`; no `sorry` except in a liveness
  theorem listed in `Proofs/Trailing.txt` with its open gap.
- Every function in `Bindings/Spec.lean` is called from `Budget/probe.c` (`SyncCoreBudgetGate` fails naming any that
  is not); `generate-swiftpm.sh`'s module lists follow `BUILD`'s.
- Behaviour is today's (the map's sections, invariants and pinning tests); a deviation is a ruling in the ledger with
  its cost, and a test that must change says why in its own commit; a pinned defect the core changes flips in its own.
- `Sources/State/` changes update `docs/state-sync.md` in the same commit (`Sources/State/CLAUDE.md`).
- TelegramCore never imports UIKit; no external download is added; Swift warnings are errors; no `[weak]`/`[unowned]`
  capture list in a local closure that also captures a `var` (root `CLAUDE.md`, Swift 6.4).
- The old path (`useLeanSyncCore` false) is byte-for-byte today's behaviour: its code is moved only where both paths
  call it, never changed.
- Commit trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; commit, never push (owner decision 6); the
  executor runs Bazel, subagents never do.

## Review Focus

1. **The manager released while the core path has effects in flight** (a request held, a reset waiting out its
   backoff, a commit's network stage): nothing reaches a released host, every disposable is disposed in `Impl.deinit`,
   and the Postbox is released within `close()`'s 5 s (no test sets `retainedPostboxAtCloseReason`). Pinned: Task 6
   `testReleasingTheManagerMidPollReleasesThePostbox`.
2. **Another process advanced the stored state** (the notification extension) while the core's projection still holds
   the old one: a push sequenced against it never writes on the wrong base (its guard rejects, a poll follows), and
   after `storeChanged` the same push applies without a request. Pinned: Task 6
   `testPushAfterAnotherWriterIsRejectedThenPolls`, `testForegroundReadsTheStoredStateBeforeThePush`.
3. **A coordinator context that ends synchronously inside `endDifferenceChain`** (a context with no channel to reset):
   the chain's events are queued before any operation behind the poll starts, as `finishPollCycle` does. Pinned: Task 2
   `channelResetsEndedDuringEndChain`, Task 6 `testEmptyResetContextDeliversBeforeTheNextBatch`.
4. **Errors other than AUTH_KEY_DUPLICATED on getDifference or getState** (a 500, an unknown 400): retried with the
   200 ms steps, never ending the cycle, `isUpdating` true throughout. Pinned: Task 5
   `testDifferenceErrorsAreRetriedByTheCore`.
5. **A handle the core drops without returning it** (an answer for a token it no longer waits for, a batch's groups
   dropped by `replace` or a gap wait): its box is released, nothing leaks across a session. Pinned: Task 4
   `testDroppedInputReleasesItsHandles`.

---

## Before Task 1

Master was taken in at the phase start (owner decision 6): `85a246791a` merges origin/master `68edd737c1`; master's
`9f8f9795d5` added the WebUI `.widget` cases itself, so `3ed79b101d` drops the branch's copies (the file now equals
master's). The merged tree builds in debug. The baseline runs on `3ed79b101d`, legacy path, into
`build-input/m2a-baseline/` (the scratchpad's `m2a-baseline.sh`): the M0 matrix (debug, `release_sim_arm64` and
`-Osize` builds, TelegramCoreTests, PostboxTests, host tests, driver tests), the release `.ipa` kept as
`build-input/lean-m2a-baseline-release-sim.ipa`, and the truth gates: small world seeds 1–5000, small with jitter
1–2000, large 1–2000, large with jitter 1–300. Ledger every count; Task 8 compares against them. The gate allows
exactly master's two `AppLogEventPrivacyTests` cases to fail (M1b's ruling 1).

## File Structure

Lean paths are under `submodules/TelegramCore/SyncCore/`, Swift paths under `submodules/TelegramCore/`.

| File | Responsibility |
|---|---|
| `Bindings/Generator.lean` (modify) | types applied to `spec.typeArgument`; a Swift name collision fails the generator |
| `Bindings/tests/Fixture.lean`, `FixtureSpec.lean`, `Host/tests/bindings_fixture_test.c` (modify) | a one-field structure and a type applied to `Nat`, round-tripped in C |
| `Bindings/tests/GeneratorTests.lean` (create) | the collision check, as an elaboration-time test |
| `SyncCore/Types.lean` (modify) | the content-bearing `UpdateGroup` cases carry `peers : H` |
| `SyncCore/Account/Boundary.lean` (modify) | requests with the limit, answers with content, `differenceTooLong`; `WritePlan` with origin, sources, merges, `updatesDate`; `CommitResult` with `forcesPoll` and `discarded`; `PollInputs`; the M2 inputs and effects |
| `SyncCore/Account/Sequencing.lean` (modify) | `Sequenced.merges`, `Sequenced.updatesDate` |
| `SyncCore/Account/Step.lean` (modify) | the queue's eight kinds and every row of the table in Task 2 |
| `SyncCore/Account/Host.lean` (create) | `Host.initial`, `Host.step` at `H := Handle` |
| `SyncCore/Core.lean`, `SyncCore/Smoke.lean` (modify, delete) | the skeleton retired; `Handle` stays in `Core.lean` |
| `SyncCore/Tests/AccountTests.lean`, `SequencingTests.lean` (modify) | the rows' `#guard`s |
| `Proofs/Account/Step.lean` (modify) | `step_wellFormed`, `step_ignores_unknown_token`, `step_tokens_fresh` for the new `step` |
| `Model/Translate.lean`, `Store.lean`, `World.lean`, `Run.lean` (modify) | the world performs the new effects |
| `Proofs/World/*.lean` (modify) | the M1b theorems about the new `step` |
| `Bindings/Spec.lean`, `Budget/probe.c`, `BUILD`, `generate-swiftpm.sh` (modify) | the account machine crosses |
| `Host/tests/bindings_smoke_test.c`, `handle_thread_test.c` (modify) | the C smoke tests on the account exports |
| `Sources/State/Core/SyncCoreContent.swift` (create) | the immutable boxes behind handles; classification of groups and answers |
| `Sources/State/Core/SyncCoreHost.swift` (create) | the inbox, `step`, effect dispatch, status, teardown |
| `Sources/State/Core/SyncCoreExecutors.swift` (create) | reads, requests, the commit executors, the reset, the chain end, custom, barrier, prebuilt |
| `Sources/State/AccountStateManager.swift` (modify) | `useLeanSyncCore`; `Impl` forwards ingress to the host |
| `Sources/Account/Account.swift`, `Sources/State/StateSyncDebugSettings.swift` (modify) | the flag, read at launch |
| `submodules/DebugSettingsUI/Sources/DebugController.swift` (modify) | the "Lean sync core" row (DEBUG) |
| `BUILD` (TelegramCore, modify) | `TelegramCoreTestsLeanSyncCore` (`env = {"LEAN_SYNC_CORE": "1"}`) |
| `Tests/StateSync/StateSyncFixture.swift`, `ResetBackoffTeardownTests.swift` (modify) | the env chooses the path |
| `Tests/StateSync/LeanSyncCoreHostTests.swift` (create) | the core path's own tests (Review Focus 1–4) |
| `Tests/SyncCore/LeanAccountCoreTests.swift` (create; `LeanCoreSmokeTests.swift` deleted) | the bindings from Swift |
| `Tests/StateSync/TruthServer/TruthSession.swift`, `TruthFlipTests.swift` (modify, create) | the flip between launches |
| `docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/` (create) | `run-core-tests.sh`, `run-core-loop.sh`; `run-truth.sh` gains `TRUTH_TARGET` |
| `docs/state-sync.md`, `Sources/State/CLAUDE.md`, `SyncCore/CLAUDE.md` (modify) | the core path |

---

### Task 1: The generator: types applied to an argument, one-field structures, name collisions

**Files:** Modify `Bindings/Generator.lean`, `Bindings/tests/Fixture.lean`, `Bindings/tests/FixtureSpec.lean`,
`Host/tests/bindings_fixture_test.c`, `BUILD`. Create `Bindings/tests/GeneratorTests.lean`.

**Interfaces:**
- Produces: `BindingSpec.typeArgument : Name := .anonymous` ("the type every parameter of a spec'd type is
  instantiated at"; the core's spec sets it to `SyncCore.Handle` in Task 4). `Ty.value (n : Name) (params : Nat)` and
  `Ty.opaqueRef (n : Name) (params : Nat)`: a type `n` applied `params` times to `typeArgument`. Swift type names stay
  `swiftPrefix ++ shortName n`; two spec'd types with one short name fail with both names.

- [ ] **Step 1: The failing tests.** In `Fixture.lean`: `structure Wrapped where n : Nat` (one field) and
  `inductive Carrier (A : Type) where | empty | one (a : A) (w : Wrapped) | many (as : Array A) (o : Option A)` with
  `deriving Inhabited, BEq, Repr`; `def echoCarrier (c : Carrier Nat) : Carrier Nat := c`,
  `def unwrap (w : Wrapped) : Nat := w.n`, `def wrapNext (w : Wrapped) : Wrapped := ⟨w.n + 1⟩`. `FixtureSpec.lean`
  lists `Wrapped` and `Carrier` both ways, the three functions, and `typeArgument := ``Nat`. In
  `bindings_fixture_test.c`: `test_carrier_round_trip` builds `one 7 ⟨3⟩`, `many [1, 2] (some 5)` and `empty`, echoes
  each and reads back the same tags and fields; `test_wrapped` checks `unwrap(⟨41⟩) == 41` and
  `unwrap(wrapNext(⟨41⟩)) == 42`. `GeneratorTests.lean` (a `lean_library` built by a new `build_test`
  `BindingsGeneratorTests`): a spec listing `BindingsFixture.Label` and a second test-module `Label` must make
  `Bindings.model` throw, checked by an `#eval` that fails elaboration when it does not throw.
- [ ] **Step 2: Run them.** `build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramCore/SyncCore:BindingsFixtureTests //submodules/TelegramCore/SyncCore:BindingsGeneratorTests`.
  Expected: FAIL: the fixture's bindings stop with "Bindings: unsupported type Carrier Nat", and the collision test's
  `#eval` reports that `model` did not throw.
- [ ] **Step 3: Implement.** `classify` accepts `some n, k` (k ≥ 1) when every argument is the constant
  `spec.typeArgument`, as the 0-argument case does; `constructors` instantiates the inductive's `numParams` parameters
  with `typeArgument` (`instantiateForall`) before the field telescope; `leanType` renders `(n A … A)`; `model`
  fails on a short-name collision among `toLean ∪ toSwift ∪ opaqueRefs`. A one-field structure needs no rule of its
  own as long as its field is an object (`Nat` is): if the C test shows otherwise, the generator passes the structure
  as its field, and the ledger says which.
- [ ] **Step 4: Run them.** Same command. Expected: PASS. Then the whole host suite
  (`//third-party/lean-runtime/... //submodules/TelegramCore/SyncCore/...`). Expected: every target passes; the core's
  generated bindings are byte-identical (compare `bazel-bin/submodules/TelegramCore/SyncCore/SyncCoreBindings/` with
  the files before the change).
- [ ] **Step 5: Commit** `Lean sync core M2a: the bindings take types applied to an argument`.

### Task 2: The account machine's M2 rows

**Files:** Modify `SyncCore/Types.lean`, `SyncCore/Account/Boundary.lean`, `Sequencing.lean`, `Step.lean`,
`SyncCore/Tests/AccountTests.lean`, `SequencingTests.lean`, `Proofs/Account/Step.lean`; `Model/Translate.lean`,
`Store.lean`, `World.lean`, `Run.lean` (only so they compile and run; their proofs are Task 3's).

**Interfaces:**
- Consumes: M1b's `Types`, `Boundary`, `Sequencing`, `Step`.
- Produces (`H` the host's content):
```lean
-- Types.lean: the content-bearing groups carry the container's chats and users.
| withPts (updates : Array (UpdateRecord H)) (peers : H)
| withQts (updates : Array (UpdateRecord H)) (peers : H)
| withSeq (updates : Array (UpdateRecord H)) (span : Span) (date : Nat) (peers : H)
| withDate (updates : Array (UpdateRecord H)) (date : Nat) (peers : H)
| reset
| updatePts (span : Span) (peers : H)
-- Boundary.lean
inductive Request where
  | getState
  | getDifference (state : AccountState) (ptsTotalLimit : Option Nat)
inductive Answer (H : Type) where
  | state (state : AccountState)
  | differenceEmpty (date seq : Nat) (content : H)
  | difference (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState) (content : H)
  | differenceSlice (messages : Array (MessageRecord H)) (updates : Array (UpdateRecord H)) (state : AccountState) (content : H)
  | differenceTooLong (pts : Nat)
  | failed (error : RequestError)
inductive PlanOrigin where | batch | difference | initialState
structure WritePlan (H : Type) where
  origin : PlanOrigin; guard : StateGuard; sources : Array H; merges : Array H
  messages : Array (MessageRecord H); updates : Array (UpdateRecord H); updatesDate : Option Nat
  state : Option AccountState
inductive CommitResult (H : Type) where
  | applied (events : Option H) (forcesPoll : Bool)
  | rejected (found : Option AccountState)
  | discarded
structure PollInputs where stored : Option AccountState; ptsTotalLimit : Option Nat
inductive Input (H : Type) where
  | launched | storeChanged (stored : Option AccountState)
  | pushed (groups : Array (UpdateGroup H)) (source : H)
  | pollInputs (token : Token) (inputs : PollInputs)
  | answered (token : Token) (answer : Answer H) | committed (token : Token) (result : CommitResult H)
  | timerFired (token : Token) | resetDone (token : Token) (stored : Option AccountState)
  | dispatched (token : Token) (incoming : Option H) | chainEnded (token : Token) (taken : Bool)
  | channelResetsEnded (events : Option H)
  | customAdded (id : Nat) | customDone (token : Token)
  | barrierAdded (subscriber : Nat) | barrierRemoved (subscriber : Nat) | probed (token : Token)
  | prebuiltAdded (finalState : H)
inductive Effect (H : Type) where
  | readPollInputs (token : Token) | send (token : Token) (request : Request)
  | commit (token : Token) (plan : WritePlan H) | replayPrebuilt (token : Token) (finalState : H)
  | startTimer (token : Token) (millis : Nat) | waitBeforeReset (token : Token) (n : Nat)
  | resetAccount (token : Token) (pts : Nat)
  | dispatch (token : Token) (events : Array H) | endChain (token : Token) (events : Array H)
  | runCustom (token : Token) (id : Nat) | probe (token : Token)
  | barrierPassed (subscribers : Array Nat) (incoming : Array H)
  | status (status : SyncStatus)
-- Sequencing.lean: `Sequenced` gains
  merges : Array H          -- per applied pts/qts span its group's peers, per applied container its peers, then every date group's, by date
  updatesDate : Option Nat  -- the earliest date group's date
-- Step.lean
inductive Op (H : Type) where
  | fetchDifference (events : Array H)
  | batchUpdates (groups : Array (UpdateGroup H)) (sources : Array H) | gapWait
  | processBatch (groups : Array (UpdateGroup H)) (sources : Array H)
  | dispatchEvents (events : Array H) | custom (id : Nat)
  | stateBarrier (subscribers : List Nat) (incoming : Array H) | replayPrebuilt (finalState : H)
inductive AfterCommit (H : Type) where
  | batch (followUp : FollowUp) (state : Option AccountState)
  | difference (isSlice : Bool) (events : Array H) (state : AccountState)
  | getState (state : AccountState) | prebuilt
inductive Running (H : Type) where
  | readInputs (token : Token) | timer (token : Token)
  | request (token : Token) (request : Request) (failures : Nat)
  | retry (token : Token) (request : Request) (failures : Nat)
  | commit (token : Token) (after : AfterCommit H)
  | resetWait (token : Token) (pts : Nat) | reset (token : Token) (pts : Nat)
  | endChain (token : Token) (events : Array H)
  | dispatch (token : Token) | custom (token : Token) | probe (token : Token)
inductive ChannelResets (H : Type) where | none | awaiting | endedEarly (events : Option H)
structure State (H : Type) where
  policy : Policy; stored : Option AccountState; queue : List (Entry H); status : SyncStatus; nextToken : Nat
  resets : Nat; channelResets : ChannelResets H
def State.step (s : State H) (input : Input H) : Stepped H   -- the table below
def batchPlan (stored : AccountState) (groups : Array (UpdateGroup H)) (sources : Array H) : WritePlan H
def differencePlan (basis : AccountState) (answer : Answer H) : Option (WritePlan H)
```
  Every new type derives `DecidableEq, Repr, Inhabited`, as M1b's do (the `#guard`s compare them; the bindings'
  array and option readers need `Inhabited`).

The rules. `insertEvents ev` (`insertDispatchEvents`): nothing when `ev` is empty; else `dispatchEvents ev` goes in
front of the first entry that is neither running nor a `dispatchEvents`, or at the end. `replace op` keeps, in order:
the running entries, the queued `processBatch`es, `op`, one `stateBarrier` joining every queued barrier's subscribers
and incoming (only when either is non-empty), the queued `replayPrebuilt`s, the queued `dispatchEvents`, the queued
`custom`s; it drops queued `fetchDifference`, `batchUpdates` and `gapWait`. `finish ev` (`finishPollCycle` with no
context): `insertEvents ev`, `status := idle`, effect `status idle`. `restart ev` (the restart arm): `insertEvents ev`,
`replace (fetchDifference #[])`. "Start" is `startFirstOperation`; every row that pops or places ends with it unless it
says otherwise. Tokens come from `nextToken` in emission order.

| Input or start | Does |
|---|---|
| start, head `fetchDifference` | `status catchingUp` if idle; `readPollInputs t` |
| start, head `batchUpdates` / `gapWait` | `startTimer t 0` / `startTimer t policy.gapWaitMillis` |
| start, head `processBatch groups sources` | stored none → pop, `replace (fetchDifference #[])`; else `commit t (batchPlan stored groups sources)` |
| start, head `dispatchEvents ev` / `custom id` / `replayPrebuilt fs` | `dispatch t ev` / `runCustom t id` / `replayPrebuilt t fs` |
| start, head `stateBarrier` | another entry queued → it moves to the end (not running) and the new head starts unless it is a barrier (Q7); alone → `probe t` |
| `launched` | `replace (fetchDifference #[])` |
| `storeChanged st` | `stored := st`; no effect |
| `pushed groups source` | last entry `batchUpdates` (running or not) → it takes the groups and the source; last `gapWait` → dropped (Q5); else `batchUpdates groups #[source]` at the end |
| `pollInputs t i`, head `readInputs t` | `stored := i.stored`; `send t' (getDifference st i.ptsTotalLimit)` for `some st`, `send t' getState` for none |
| `answered t a`, `getDifference b l`, failures n | `differenceTooLong p` → `resets + 1`, `waitBeforeReset t' (resets + 1)`, running `resetWait t' p`; a difference kind → `commit t' (differencePlan b a)`; `failed (definite 406 "AUTH_KEY_DUPLICATED")` → `resets := 0`, running `endChain t' events`, effect `endChain t' events`; anything else → `startTimer t' (retryDelay (n+1))`, running `retry` |
| `answered t a`, getState | `state st` → `commit t' { origin := .initialState, guard := .noState, state := some st, … empty }`; else retry |
| `timerFired t` | `batchUpdates g s` → pop, `processBatch g s` at the head; `gapWait` → pop, `replace (fetchDifference #[])`; `retry` → resend with a new token; `resetWait t p` → `resetAccount t' p`, running `reset t' p` |
| `resetDone t st`, head `reset t` | `stored := st`; pop; `fetchDifference events` at the head (the chain goes on, invariant 11) |
| `committed t (applied ev fp)`, batch `fu st` | `stored := st.or stored`; pop; `insertEvents ev`; then `poll` if `fp` else `fu`: apply → start; awaitGap → `gapWait` at the end; poll → `replace (fetchDifference #[])` |
| `committed t (rejected f)` / `discarded`, batch | `stored := f` (rejected only); pop; `replace (fetchDifference #[])` |
| `committed t (applied ev _)`, difference `slice ev₀ st` | `resets := 0`, `stored := st`; slice → pop, `fetchDifference (ev₀ ++ ev)` at the head; final → running `endChain t' (ev₀ ++ ev)`, effect `endChain t' …` |
| `committed t (rejected f)` / `discarded`, difference `_ ev₀ _` | `resets := 0`, `stored := f` (rejected only); pop; `restart ev₀` |
| `committed t (applied _ _)`, getState `st` | `resets := 0`, `stored := some st`; pop; `restart (head events)` |
| `committed t (rejected f)` / `discarded`, getState | `stored := f` (rejected only); pop; `restart #[]` |
| `committed t r`, prebuilt | pop; `insertEvents ev` for `applied ev _` |
| `chainEnded t taken`, head `endChain t ev` | pop; not taken → `finish ev`; taken and `endedEarly ev'` → `channelResets := none`, `finish ev'`; taken otherwise → `channelResets := awaiting` (`catchingUp` stays) |
| `channelResetsEnded ev` | head `endChain` running → `channelResets := endedEarly ev`, no effect; `awaiting` → `none`, `finish ev`; otherwise nothing |
| `dispatched t inc`, head `dispatch t` | pop; `inc` appended to every barrier's incoming |
| `customAdded id` / `prebuiltAdded fs` | `custom id` / `replayPrebuilt fs` at the end |
| `customDone t`, head `custom t` | pop |
| `barrierAdded s` | the first barrier (running or not) takes `s`; none → `stateBarrier [s] #[]` at the end |
| `barrierRemoved s` | the first `s` leaves each barrier; no start |
| `probed t`, head `probe t` | pop; queue empty → `barrierPassed subscribers incoming`; else the barrier at the end (not running) |
| a token the head does not wait for | nothing (`{ state := s, effects := #[] }`) |

`batchPlan`: `origin := .batch`, `sources`, the sequenced `merges`, `updates`, `updatesDate`, guard `.state stored` and
`state := some sequenced.state` when a span applied, else `.unguarded` and none; the follow-up from `sequence` as in
M1b. `differencePlan b`: `origin := .difference`, guard `.state b`, `sources := #[content]`, `merges := #[]`,
`messages`/`updates` the answer's, `updatesDate := none`, `state` the answer's (`differenceEmpty`: `b` with its date
and seq).

- [ ] **Step 1: The failing tests.** `SyncCore/Tests/AccountTests.lean` (`H := Nat`; M1b's `s10`, `s'`, `s11`; `h` for
  content, `pi st l := { stored := st, ptsTotalLimit := l }`). Every M1b test keeps its meaning with today's queue:
  `launched` takes no state and the poll reads first (`launched` → `#[readPollInputs (t 0)]`, `pollInputs (t 0) (pi
  (some s10) none)` → `#[send (t 1) (getDifference s10 none)]`), so tokens shift; a chain's end goes through
  `endChain`/`chainEnded`; events are delivered by `dispatch t` from the queue. New tests, each listing its last
  input's effects:
  - `limitRidesInTheRequestAndItsRetries`: `pi (some s10) (some 10000)` → `send (t 1) (getDifference s10 (some
    10000))`; `failed (definite 500 "X")`, the timer → `send (t 3) (getDifference s10 (some 10000))`.
  - `chainEndQueuesThenDispatches`: a slice with events `7` and a final difference with `8`: the final commit's result
    → `#[endChain (t k) #[7, 8]]`; `chainEnded (t k) false` → `#[status idle, dispatch (t k+1) #[7, 8]]`;
    `dispatched (t k+1) none` → `#[]`.
  - `takenChainWaitsForChannelResets`: `chainEnded (t k) true` → `#[]`, status `catchingUp`; a push then →
    `#[startTimer _ 0]` (the queue runs); `channelResetsEnded (some 9)` → `#[status idle, dispatch _ #[9]]`.
  - `channelResetsEndedDuringEndChain`: `channelResetsEnded (some 9)` while `endChain (t k)` runs → `#[]`; then
    `chainEnded (t k) true` → `#[status idle, dispatch _ #[9]]`, with a queued `batchUpdates` behind it still queued
    (Review Focus 3).
  - `tooLongResetsThenPollsAgain`: `differenceTooLong 500` → `#[waitBeforeReset (t 2) 1]`; `timerFired (t 2)` →
    `#[resetAccount (t 3) 500]`; `resetDone (t 3) (some s500)` (`s500` := `s10` with pts 500) →
    `#[readPollInputs (t 4)]`; then `pi (some s500) none` → `send _ (getDifference s500 none)`.
  - `consecutiveResetsCountUp`: a second `differenceTooLong` in the same chain → `waitBeforeReset _ 2`; after an
    applied difference, the next `differenceTooLong` → `waitBeforeReset _ 1`.
  - `resetKeepsTheChainsEvents`: events `7` from a slice before the reset are in the final `endChain`.
  - `pushDuringResetWaitsBehindIt`: a push while `reset` runs → `#[]`; it runs after the follow-up poll's chain.
  - `batchPlanCarriesSourcesAndMerges` (from idle at `s'`): `pushed #[.withPts #[u 11] 50] 60`, fire → `#[commit _
    { origin := .batch, guard := .state s', sources := #[60], merges := #[50], messages := #[], updates := #[u 11],
    updatesDate := none, state := some s11 }]`.
  - `forcedPollQueuesTheBatchsEventsBehindIt`: `applied (some 9) true` → `#[status catchingUp, readPollInputs _]`;
    the batch's `9` is dispatched after that poll's chain, before its events.
  - `discardedBatchPolls`: `discarded` → `#[status catchingUp, readPollInputs _]`, stored unchanged.
  - `restartQueuesEventsBehindTheNewPoll`: a slice with `7`, then the next commit `rejected (some s20)` →
    `#[readPollInputs _]`; the new chain's end → `#[status idle, dispatch _ #[7]]`, then `#[dispatch _ #[8]]`.
  - `queuedBarrierLetsNewerEventsOvertake` (Q4-order, `testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued`):
    `barrierAdded 1` while a batch commits; `applied (some 9) true`; the poll's chain ends with `8` → `dispatch _ #[8]`
    comes before `dispatch _ #[9]`, and the barrier probes last.
  - `barrierAloneProbesThenPasses`: idle, `barrierAdded 1` → `#[probe (t k)]`; `probed (t k)` →
    `#[barrierPassed #[1] #[]]`.
  - `barrierStepsAsideAndCollectsIncoming`: `barrierAdded 1` behind a running batch, events dispatched with incoming
    `5`, then alone → `#[barrierPassed #[1] #[5]]`; `barrierAdded 2` joins, `barrierRemoved 1` → `#[barrierPassed #[2] …]`.
  - `customRunsInItsTurn`: `customAdded 7` behind a running poll → `#[]`; after the chain's dispatch → `#[runCustom _ 7]`.
  - `replaceKeepsTheLegacyEntriesInOrder`: queued prebuilt `40`, events `#[3]`, custom `7`, barrier `[1]`, then a gap
    wait's fire → the queue is `[fetchDifference, stateBarrier [1] #[], replayPrebuilt 40, dispatchEvents #[3], custom 7]`.
  - `prebuiltReplaysAndQueuesItsEvents`: idle, `prebuiltAdded 40` → `#[replayPrebuilt (t k) 40]`; `committed (t k)
    (applied (some 9) false)` → `#[dispatch _ #[9]]`.
  - `storeChangedMovesTheProjection`: idle at `s10`, `storeChanged (some s20)` → `#[]`; then push `u 21` and fire →
    the plan's guard `.state s20`, state `s21`.
  - `unknownTokenIsIgnored`: every input with a token, for a token the head does not wait for → no effect, state
    unchanged.
  `SequencingTests.lean`: `seqContainerMergesOnce` (`withSeq #[a, b] ⟨2, 1⟩ 120 50` applied → merges `#[50]`, seq 2,
  date 120), `dateGroupsMergeByDate` (`withDate _ 130 51`, `withDate _ 125 52` → merges `#[52, 51]`, `updatesDate :=
  some 125`), `updatePtsMergesItsPeers` (`updatePts ⟨11, 1⟩ 53` → merges `#[53]`), `appliedWebPageMergesNothing` (an
  already-applied web page → collected, no merge), `afterHoleKeepsBothGaps` (`run #[.withPts #[p 12 1, p 12 2] _]` →
  both gaps, `missingUpdates`, state `s0`: M1b's deferred minor).
- [ ] **Step 2: Run them.** `build-input/bazel-9.2.0-darwin-arm64 build //submodules/TelegramCore/SyncCore:SyncCoreLeanTests`.
  Expected: FAIL (elaboration errors: the new constructors do not exist).
- [ ] **Step 3: Implement** the boundary, `sequence`'s merges and date, and each row as a named function in
  `Step.lean`, beside M1b's; `State.step` matches every input. Update `Proofs/Account/Step.lean`: `step_wellFormed`,
  `step_ignores_unknown_token` (now over `answered`, `committed`, `timerFired`, `pollInputs`, `resetDone`,
  `dispatched`, `chainEnded`, `customDone`, `probed`) and `step_tokens_fresh`. Update `Model/` so it compiles and runs
  (groups carry `peers := ()`, `pushed push ()`, `Request.wire` passes the limit, `launched` without state, the store's
  results `applied ev false`; `World.performEffect`: `readPollInputs t` → `pollInputs t { stored := store.state,
  ptsTotalLimit := none }` into the inbox, `dispatch t _` → `dispatched t none`, `endChain t _` → `chainEnded t false`,
  the others the world never meets leave it unchanged).
- [ ] **Step 4: Run them.** The Lean tests, then `//submodules/TelegramCore/SyncCore:SyncCoreProofsCheck` and
  `:ModelLeanTests`, then the debug app build (`run-make.sh build`). Expected: PASS; the app builds (the proof check
  is one of its inputs). `ModelProofsTest` fails, as decision 13 says; nothing else does.
- [ ] **Step 5: Commit** `Lean sync core M2a: the account machine runs today's whole queue`.

### Task 3: The world follows the machine

**Files:** Modify `Model/World.lean`, `Model/Run.lean`, `Proofs/World/*.lean`, `Proofs/Trailing.txt` (only if a
liveness theorem trails), `SyncCore/CLAUDE.md` (the world section).

**Interfaces:**
- Consumes: Task 2's `step` and world.
- Produces: `agrees_always`, `pts_monotone`, `deletes_only_known` (M1b's strong form), `synced_stable`,
  `terminal_synced`, `quiescent_bounded`, `synced_reachable`, the server laws, as M1b states them, about the new
  `step`. `World.bound` may change if the measure needs more steps per chain (the read, the chain end, the dispatch);
  the ledger records the new bound.

- [ ] **Step 1: The failing check.** `build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramCore/SyncCore:ModelProofsTest`.
  Expected: FAIL (Task 2's red window): the errors name the proofs the new rows break.
- [ ] **Step 2: Re-prove.** The invariants gain the clauses the new rows need: the queue holds no `custom`,
  `stateBarrier` or `replayPrebuilt`, the head never runs `resetWait`, `reset` or `probe`, `channelResets` is `none`,
  and every poll's request carries no limit (the world feeds none of what reaches them); `dispatch`, `readInputs` and
  `endChain` tokens are pending exactly as the world performs them; the measure counts them. Proof style as M1b's
  (rows as equations rewritten into, one lemma per row, `World.after`). Safety may not trail; a liveness theorem
  that does not close goes to `Proofs/Trailing.txt` with its gap written beside it.
- [ ] **Step 3: Run the checks.** `ModelProofsTest`, `SyncCoreProofsCheck`, `ModelLeanTests`, `SyncCoreLeanTests`.
  Expected: PASS; `Tools/AxiomCheck.lean` reports only the three standard axioms (and `sorryAx` only for a theorem
  `Trailing.txt` lists).
- [ ] **Step 4: Run the world.** `WorldRunTests` in TelegramCoreTests, then
  `bash docs/superpowers/plans/2026-10-26-lean-sync-core-m1b/run-world.sh 1 20000 <out>` (account shape and small
  limits as M1b ran them). Expected: every seed `result=ok`; the ledger gets the largest `quiescentSteps` against its
  bound.
- [ ] **Step 5: Commit** `Lean sync core M2a: the world's theorems about the new step`.

### Task 4: The account machine crosses the bindings

**Files:** Create `SyncCore/Account/Host.lean`, `Tests/SyncCore/LeanAccountCoreTests.swift`. Modify
`Bindings/Spec.lean`, `Budget/probe.c`, `BUILD`, `generate-swiftpm.sh`, `SyncCore/Core.lean`,
`Host/tests/bindings_smoke_test.c`, `Host/tests/handle_thread_test.c`, `SyncCore/CLAUDE.md`. Delete
`SyncCore/Smoke.lean`, `Tests/SyncCore/LeanCoreSmokeTests.swift`.

**Interfaces:**
- Consumes: Task 1's `typeArgument`, Task 2's machine.
- Produces, in `SyncCore.Account.Host`:
```lean
def initial (policy : Policy) : State Handle := Account.initial policy
def step (s : State Handle) (input : Input Handle) : State Handle × Array (Effect Handle) :=
  ((s.step input).state, (s.step input).effects)   -- one `step` call in the compiled code (a `let` of the result is fine)
```
  The spec: `toLean := #[Policy, AccountState, Span, Token, PeerId, UserId, ChatId, ChannelId, MessageId,
  MessageRecord, UpdateKind, UpdateRecord, UpdateGroup, Answer, RequestError, CommitResult, PollInputs, Input]`,
  `toSwift := #[Effect, Request, WritePlan, PlanOrigin, StateGuard, SyncStatus, AccountState, Token, MessageRecord,
  UpdateRecord, UpdateKind, MessageId, PeerId, UserId, ChatId, ChannelId, Span, SpanClass]`, `opaqueRefs :=
  #[Account.State]`, `typeArgument := ``SyncCore.Handle`, functions `Host.initial`, `Host.step`, `classify`. Swift
  gets `syncCoreInitial(policy:) -> SyncCoreStateRef` and `syncCoreStep(_ s: SyncCoreStateRef, _ input: SyncCoreInput)
  -> [SyncCoreEffect]`, which replaces `s`'s object in place.

- [ ] **Step 1: The failing tests.** `LeanAccountCoreTests.swift`: `testLaunchReadsThenPolls` (`initial`, `launched`
  → `[.readPollInputs(token: 0)]`; `pollInputs` with `AccountState(pts: 10, qts: 0, date: 100, seq: 1)` and limit
  10000 → `[.send(token: 1, request: .getDifference(…, ptsTotalLimit: 10000))]`); `testPushedContentComesBackInThePlan`
  (an idle core, a `withPts` group whose record's content and peers are Swift objects, fired → the commit plan's
  `updates[0].content` and `merges[0]` are those objects, `===`); `testDroppedInputReleasesItsHandles` (Review Focus 5:
  objects in a push the gap wait drops, and in an answer for an unknown token, are released once the call returns:
  weak references go nil); `testAuthKeyDuplicatedEndsTheCycle`. `bindings_smoke_test.c` and `handle_thread_test.c` move
  to the account exports (a launch, a push holding a handle, the handle released on whichever thread drops the core).
- [ ] **Step 2: Run them.** The host tests, then TelegramCoreTests (`run-make.sh test`). Expected: FAIL: the
  generated Swift has no `syncCoreStep` for the account machine.
- [ ] **Step 3: Implement** `Host.lean`, the spec, the probe calling `Host.initial`, `Host.step` and `classify`, the
  module lists (`BUILD`'s `SyncCoreLean` srcs, `generate-swiftpm.sh`'s compile, proofs and shaker lists), and remove
  the skeleton. `SyncCoreBudgetGate` must list the kept stdlib variables the shaker initializes; a new one the shaker
  misses is a shaker bug to fix here, not an exception.
- [ ] **Step 4: Run them.** Host tests, TelegramCoreTests, the debug app build, `bash generate-swiftpm.sh` (exit 0).
  Expected: PASS; TelegramCoreTests' count is the baseline's minus `LeanCoreSmokeTests`' 7 plus the new 4, with only
  the two allowed failures.
- [ ] **Step 5: Commit** `Lean sync core M2a: the account machine's bindings`.

### Task 5: The host: launch, the poll, the push path

**Files:** Create `Sources/State/Core/SyncCoreContent.swift`, `SyncCoreHost.swift`, `SyncCoreExecutors.swift`,
`Tests/StateSync/LeanSyncCoreHostTests.swift`, `docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-tests.sh`.
Modify `Sources/State/AccountStateManager.swift`, `Sources/Account/Account.swift` (pass `false`),
`Tests/StateSync/StateSyncFixture.swift`, `Tests/StateSync/ResetBackoffTeardownTests.swift`,
`submodules/TelegramCore/BUILD`, `docs/state-sync.md`.

**Interfaces:**
- Consumes: Task 4's Swift bindings.
- Produces:
  - `AccountStateManager.init(…, gapWaitTimeout: Double = …, useLeanSyncCore: Bool = false)`; `Impl` holds
    `let core: SyncCoreHost?`, built in `init` when the flag is set; `reset()`, `addUpdateGroups`,
    `addCustomOperation`, `pollStateUpdateCompletion`, `addReplayAsynchronouslyBuiltFinalState` forward to it (the
    barrier's and prebuilt replays' effects are Task 6's); nothing else in `Impl` changes for the old path.
  - `final class SyncCoreHost` (owned by `Impl`, on `Impl.queue`; it holds `Impl` weakly, `weak var impl: Impl?`, as
    `ChannelResetCoordinator`'s `cycleEnded` does, and its collaborators strongly: postbox, network, the event hub, the
    coordinator, the queue; so `Impl.deinit` runs while effects are in flight and tears the host down):
    `feed(_ input: SyncCoreInput)` appends to the inbox
    and, unless already draining, drains it: one `syncCoreStep` per input, then each effect in order.
    `func launched()`, `func pushed(_ groups: [UpdateGroup])`, `func addCustom(_ signal:) -> Signal<Void, NoError>`.
    Status: `catchingUp` sets `currentIsUpdatingValue = true`; `idle` sets it false and calls
    `eventHub.notifySignificantStateUpdateCompleted()`.
  - Boxes (`final class`, `let` fields only): `SyncCoreUpdateBox(update: Api.Update)`, `SyncCorePeersBox(users:
    [Api.User], chats: [Api.Chat])`, `SyncCoreGroupsBox(groups: [UpdateGroup])`, `SyncCoreDifferenceBox(difference:
    Api.updates.Difference)`, `SyncCoreEventsBox(events: AccountFinalStateEvents)`. Classification:
    `syncCoreGroups(_ groups: [UpdateGroup]) -> [SyncCoreUpdateGroup]` (`apiUpdatePtsRange`/`apiUpdateQtsRange` spans,
    `.updateWebPage` → `.webPage`, else `.other`; `updateChannelPts` and `ensurePeerHasLocalState` cross only in the
    groups box), `syncCoreAnswer(_ difference: Api.updates.Difference) -> SyncCoreAnswer`.
  - Executors: `readPollInputs` (decision 4), `send` (decision 8: `requestDifference(network:from:ptsTotalLimit:
    policy: .mainApp)` or `updates.getState`, answers and `MTRpcError`s hop to the queue and are fed), `startTimer`
    (`Timer` on the queue; cancelled at teardown), `commit` by origin: `.batch` (decision 5:
    `initialStateWithUpdateGroups` over the sources' groups, the guard against the snapshot's state, the merges, the
    state, `finalStateWithUpdates`, then one transaction with the pre-cached resources and `applyReplay(.verified)`,
    the found state read in it), `.difference` (`applyDifferenceAnswer`, with the coordinator's closure unless the
    poll's read found the disable key), `.initialState` (`changedState` when a record exists, as today); `dispatch`
    (`runDispatchEvents`' body: `eventHub.dispatch`, `dispatchAfterNotificationMessages`, `appliedQtsPromise`, the
    incoming ids in a box); `endChain` (`channelResetCoordinator.endDifferenceChain(events:)`, then
    `chainEnded taken`; the coordinator's `cycleEnded` feeds `channelResetsEnded`); `runCustom`. The host calls the
    coordinator's `addAsyncResetChannels` itself (from the poll's read and from the difference's closure, hopping to
    the queue as today): `Impl.addAsyncResetChannels` asserts on the old queue's head.
  - The runtime audit (spec section 8), DEBUG only: after an applied commit whose plan has a state, the executor
    compares the stored state read in the replay's transaction with it and calls `assertionFailure` on a mismatch,
    so every test on the core target checks it.
  - Logs: `logDifferenceAnswer` per answer, and one `State` line per chain end (`SyncCoreHost: chain ended, pts …,
    taken …`) and per reset (`SyncCoreHost: reset n … to pts …`), in place of `DifferenceChainLog`'s summary.
  - The test target `TelegramCoreTestsLeanSyncCore`: the same `TelegramCoreTestsLib` and runner,
    `env = {"LEAN_SYNC_CORE": "1"}`; `StateSyncFixture.makeStateManager` and `ResetBackoffTeardownTests` pass
    `useLeanSyncCore: ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1"`.
  - `run-core-tests.sh [CLASS …]`: bazel test of the core target with `--test_filter=<CLASS>` per class (all classes
    when none), each log kept, the `Executed` lines printed.

- [ ] **Step 1: The failing tests.** `LeanSyncCoreHostTests` (skipped unless `LEAN_SYNC_CORE=1`):
  `testLaunchPollsOnceAndGoesIdle` (`isUpdating.values == [true, false]`, `requestNames == [getDifference]`),
  `testInOrderPushAppliesWithoutARequest`, `testHoleAppliesPrefixThenPollsAfterGapWait` (`[true, false, true,
  false]`), `testDifferenceErrorsAreRetriedByTheCore` (Review Focus 4: two `.error(code: 500, text: "X")` then an empty
  difference → three `getDifference`, `isUpdating` true until the third), `testDrainWaitsForTheQueue` (a custom
  operation completes after a running poll's chain). With the core target built, run
  `run-core-tests.sh LeanSyncCoreHostTests PushCharacterizationTests DifferenceCharacterizationTests`.
- [ ] **Step 2: Expected:** FAIL: the target does not exist yet / every core-path test times out waiting for
  `isUpdating` false.
- [ ] **Step 3: Implement** the host, the boxes and these executors; `docs/state-sync.md` gains "The core path"
  (the host, the effects, decisions 2–9) in the same commit.
- [ ] **Step 4: Run them.** `run-core-tests.sh LeanSyncCoreHostTests PushCharacterizationTests
  DifferenceCharacterizationTests PushOrderingPinTests SeqContainerEdgeTests EventDeliveryOrderTests`; then
  `run-make.sh test` (the old path, the whole suite). Expected: the host tests pass; the five suites pass except tests
  that need Task 6's rows (the reset, the barrier, prebuilt replays), each named in the ledger; the old path's
  TelegramCoreTests equal Task 4's count with only the two allowed failures.
- [ ] **Step 5: Commit** `Lean sync core M2a: the host runs the poll and the push path`.

### Task 6: The host: the reset, the barrier, prebuilt replays, the foreground, teardown

**Files:** Modify `SyncCoreHost.swift`, `SyncCoreExecutors.swift`, `SyncCoreContent.swift`,
`LeanSyncCoreHostTests.swift`, `docs/state-sync.md`.

**Interfaces:**
- Consumes: Task 5's host.
- Produces: executors for `waitBeforeReset n` (`AccountStateManager.consecutiveResetDelay(n)` seconds; 0 feeds the
  fire at once), `resetAccount p` (`_internal_resetAccountState(… pts: p)` held in `Impl.accountResetDisposable`,
  disposed only in `deinit`; on completion the stored state is read and `resetDone` fed), `probe` (`help.test`,
  completion or error → `probed`), `barrierPassed` (each subscriber called with the incoming ids, as
  `runStateBarrier`), `replayPrebuilt` (`runReplayPrebuilt`'s body; the caller's completion runs whatever the replay
  returned); the box `SyncCorePrebuiltBox(finalState: AccountFinalState, completion: () -> Void)`; barrier
  subscriber ids from `Impl.getNextId()`; `storeChanged` fed with the stored state when `shouldKeepOnlinePresence`
  goes from false to true; `SyncCoreHost.tearDown()` from `Impl.deinit`: every effect's disposable disposed, the
  inbox dropped, no input fed after it.

- [ ] **Step 1: The failing tests** (`LeanSyncCoreHostTests`): `testReleasingTheManagerMidPollReleasesThePostbox`
  (Review Focus 1: a held `getDifference`, the manager released, `close()` finds the Postbox gone within 5 s; again
  with a reset waiting out a 1 s backoff); `testPushAfterAnotherWriterIsRejectedThenPolls` and
  `testForegroundReadsTheStoredStateBeforeThePush` (Review Focus 2: idle at pts 100, the test writes pts 105 behind the
  manager's back; a push at 106: without the foreground → its commit is rejected, one `getDifference` from 105; with
  `shouldKeepOnlinePresence` going true first → applied, no request); `testEmptyResetContextDeliversBeforeTheNextBatch`
  (Review Focus 3: a difference that calls `asyncResetChannels` with no peers, and a push queued behind the poll: the
  chain's events reach `notificationMessages` before the push's batch is replayed).
- [ ] **Step 2: Run them** with `run-core-tests.sh LeanSyncCoreHostTests ResetCharacterizationTests
  ResetGhostTailTests ResetBackoffTeardownTests StateBarrierCharacterizationTests ChannelSyncCharacterizationTests`.
  Expected: FAIL (the rows' effects are not performed).
- [ ] **Step 3: Implement**; `docs/state-sync.md`'s "The core path" gains the reset, the barrier, prebuilt replays,
  the foreground read and teardown.
- [ ] **Step 4: Run them** (same command, then `run-make.sh test`). Expected: PASS; the old path unchanged.
- [ ] **Step 5: Commit** `Lean sync core M2a: the host runs the reset, the barrier and prebuilt replays`.

### Task 7: Every suite on the core target

**Files:** Create `docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-loop.sh`. Modify the host and
executors where a test finds them wrong; a test only where the core path legitimately differs (its own commit,
saying why).

- [ ] **Step 1: Run the whole core target.** `python3 build-system/Make/Make.py … test … --target
  //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore`. Expected at first: some failures; each is ledgered with
  its cause before anything changes.
- [ ] **Step 2: Fix each failure at its cause** (superpowers:systematic-debugging): a host or executor bug is fixed
  with the failing test as its RED; a difference the core path must keep is a ruling, and the test changes in its own
  commit (conditioned on the path, with why). Q5's and Q8's pins stay as they are on both targets (decisions 3, 9).
- [ ] **Step 3: Run both targets.** Expected: each executes the same tests; the only failures are the two allowed
  `AppLogEventPrivacyTests` cases.
- [ ] **Step 4: Twenty consecutive runs** of the core target (`run-core-loop.sh 1 20 <out>`: `Make.py test --target
  …LeanSyncCore` per run, stopping at the first run with a failure other than the two allowed). Expected: 20 runs, no
  other failure.
- [ ] **Step 5: Commit** each fix as it lands (`Lean sync core M2a: <what the core path got wrong>`); the ledger line
  for this task lists them.

### Task 8: The truth gates on the core path, and the flip between launches

**Files:** Create `Tests/StateSync/TruthServer/TruthFlipTests.swift`. Modify `TruthSession.swift`,
`docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh` (`TRUTH_TARGET`, default
`TelegramCoreTests`, used for the target and its test log path).

**Interfaces:**
- Produces: `TruthSessionDriver.init(…, flipsImplementation: Bool = false)`: each `launch()` after the first builds
  the manager with the other `useLeanSyncCore` (the first follows `LEAN_SYNC_CORE`); `converge()`'s relaunch flips
  too.

- [ ] **Step 1: The failing test.** `TruthFlipTests.testSessionsThatFlipAtEveryLaunchEndExact`: seeds 1–200 of
  `makeTruthSession` (small world), `flipsImplementation: true`, each `compare()` empty and `driver.close()` true.
  Expected before the driver change: it does not compile (no `flipsImplementation`).
- [ ] **Step 2: Implement** the driver option; run the test on both targets. Expected: PASS on both.
- [ ] **Step 3: The truth gates on the core target**, each with `TRUTH_TARGET=TelegramCoreTestsLeanSyncCore`:
  small 1–5000, small jitter 1–2000, large 1–2000, large jitter 1–300. Expected: each seed's result equals the
  baseline's (`exact` where the baseline is exact); any seed that differs is investigated to its cause and either
  fixed (with a seed test, as `testTheLargeWorldFirstPostSeedEndsExact` was) or ledgered as a ruling.
- [ ] **Step 4: Run the flip at scale**: seeds 1–2000 of the flip test through a `TRUTH_SEEDS`-style variable
  (`TRUTH_FLIP_SEEDS`), on the legacy target. Expected: all exact.
- [ ] **Step 5: Commit** `Lean sync core M2a: truth sessions flip between the core and the old path`.

### Task 9: The flag, the app, the gates and the notes

**Files:** Modify `Sources/State/StateSyncDebugSettings.swift` (`useLeanSyncCore: Bool?`, decoding old data as nil),
`Sources/Account/Account.swift` (`accountWithId` reads it under `#if DEBUG`, `Account.init` passes it on; the
`standaloneStateManager` keeps `false`), `submodules/DebugSettingsUI/Sources/DebugController.swift` (a "Lean sync core"
switch next to "Difference limit", DEBUG only, effective at the next launch), `docs/state-sync.md`,
`Sources/State/CLAUDE.md` (the flag and the core target in "Behaviour is pinned"), `SyncCore/CLAUDE.md` (the host,
the bindings, what the world reaches now), the project memory.

- [ ] **Step 1: The failing test.** `StateSyncDebugSettingsCodingTests.testUseLeanSyncCoreRoundTripsAndDefaultsToNil`
  (old data without the key decodes as nil; true round-trips). Run it: FAIL (no field).
- [ ] **Step 2: Implement** the field, the read, the row; the test passes.
- [ ] **Step 3: The app on the simulator** (the "iPhone 18 Pro" simulator, `3A36B4F5…`, the only one agents
  install on): the debug build installed by the whole-`.app` copy (root `CLAUDE.md`), the switch on, the app
  relaunched; the Widget Bot (test servers) answers `/ticker_shared` and the reply appears in the open chat without a
  reopen; the app killed while a message arrives and relaunched: the message is there; the switch off, relaunched,
  the same. Screenshots of each step, and the `State` log lines of the core path (the host logs one line per poll's
  end and per reset) kept in the scratchpad.
- [ ] **Step 4: The verification matrix** (the M0 script, plus the core target and the world runs): debug,
  `release_sim_arm64`, `-Osize` builds; TelegramCoreTests on both targets; PostboxTests; host tests; driver tests;
  `run-world.sh` 1–20000; `run-model-diff.sh` 1–1000. Expected: green but the two allowed failures. Size: the
  stripped `TelegramCoreFramework` of the release `.ipa` against `lean-m2a-baseline-release-sim.ipa`; the core's share
  (M0's 255,264 bytes plus this growth) under 524,288, or the ledger says why.
- [ ] **Step 5: Commit** `Lean sync core M2a: the Debug Settings flag, notes`; update the memory's Lean sync core
  entry (M2a done, M2b's list).

## After M2a: M2b's list

The world reaches the reset (the store with holes, `Agrees` outside them, the model's `getDialogs`/`getPinnedDialogs`
answers already exist in `Model/Answers.lean`, `deletes_only_known`'s ghost-tail disjunct) and `pts_total_limit`; a
second writer (an environment step that applies a correct difference to the store, what the extension's poll does),
which makes `storeChanged` and guard rejections reachable; the legacy inputs; `extension_never_resets` with the
extension under `Policy.notificationExtension` (`Int32.max` as the request date, the stored date kept, inline channel
resets, no events, its time budget); the server-controlled key; the input recorder and its Debug Settings export;
release, `-Osize` and device builds exercised on real accounts; the size and start-up budget on device; Telegram-Mac's
SwiftPM build of the phase; the CI job for the world proofs and the core target; M1b's deferred minors that remain.
