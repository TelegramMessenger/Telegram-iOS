# Lean Sync Core M2b: Ready for Testers — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Everything that must hold before the Lean sync core's flag goes on for testers (spec section 12, owner
decisions 3 and 4): the world reaches the reset, `pts_total_limit`, a second writer and the legacy inputs, and the
safety theorems, `extension_never_resets` and the liveness theorems hold there; the notification extension runs its
own core; the flag is a server-controlled key; the host can record a session's inputs; release, `-Osize` and signed
device builds are exercised on real accounts within the size and start-up budget; Telegram-Mac builds the phase; CI
runs the world proofs and the core target. M2 then lands on master (owner decision 6).

**Architecture:** Part A grows the model, Part B ships. `Account.Policy` gains the extension's policy, and the machine
gains its rows (decision 3). The world gets holes in the store, the reset with its dialogs answers, the limit in every
request, a second core on the same store under the extension's policy, and environment choices for the legacy inputs.
The world proofs are redone over it (decisions 4–6). On the Swift side `standaloneStateManager` gets the core path,
the key replaces the DEBUG-only read in `accountWithId` (the Debug switch stays as an override), and the host gains a
ring buffer of inputs with a replay test. The truth server gains a second writer between steps.

**Tech Stack:** as M2a: Lean v4.34.1 (core tactics only), the M0/M1 Bazel rules and bindings generator, Swift 6.4 /
SwiftSignalKit / Postbox in TelegramCore, XCTest on both test targets, the truth server.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` (sections 5, 6.8, 7, 8, 9, 11, 12 "M2"; owner
decisions 3–6). The extension's behaviour reproduced is the map's (`docs/state-sync.md`, "`DifferencePolicy`: app vs
extension", "Outcomes"), pinned by `NotificationExtensionPollCharacterizationTests`, `NotificationExtensionPollOutcomeTests`
and `PtsTotalLimitNotificationExtensionTests`. M2a's plan (`2026-10-27-lean-sync-core-m2a.md`), its "After M2a: M2b's
list" and its ledger (`2026-10-27-lean-sync-core-m2a/handoff/ledger.md`: the rulings and the three deferred minors) are
where this plan starts.

## Scope and the decisions this plan makes

These are the calls, for the owner to check before execution:

1. **Two parts, one plan, two merge points.** Part A (Tasks 1–5, Lean only) ends with the world proofs green and
   `Proofs/Trailing.txt` empty; Part B (Tasks 6–13) ships. Part A touches no Swift, so Part B's Swift tasks (6, 7, 9,
   10) may run beside it; Task 7's bindings wait for Task 1. M2 lands on master after Task 13, not after a part.
2. **The extension is a second core, not an environment step.** M2a's list allowed modelling the extension's poll as
   an environment step that applies a correct difference. `extension_never_resets` must be a statement about the
   core under `Policy.notificationExtension`, and the same core is what ships in the extension, so the world gets a
   second `core` field under that policy, on the same store and server, with its own requests, timers and kills. The
   extension's core polls only (it has no pushes: the extension receives none through the update stream).
3. **The extension's policy is a field, not a second machine.** `Policy` gains `kind : PolicyKind` (`mainApp |
   notificationExtension`). Under `.notificationExtension`: the request date is `Int32.max` and the commit keeps the
   stored date (`.verifiedKeepingStoredDate`); `differenceTooLong` ends the poll as done, writing nothing (invariant
   13), and never starts `waitBeforeReset`/`resetAccount`; channel resets are inline (no `endChain` wait); events are
   not dispatched; no `getState` (no inner state: done, no request); the limit is read before every try; and the time
   budget arrives as `budgetExpired`, after which no new request starts and the running commit is answered as today
   (the extension's process ends; nothing is held).
4. **Holes and the reset in the store model.** The store gains holes per chat (ranges of ids it does not vouch for).
   The reset (`resetAccount pts`) writes the server's dialogs (`getDialogs`, `getPinnedDialogs`, the model's
   `Answers.lean` already answers them), the account state at the reply pts, and marks each listed chat's history
   below its top a hole. `Agrees` holds outside holes; `deletes_only_known` gains the ghost-tail disjunct (a deletion
   by the reset of a message created after the reply pts, which the follow-up difference brings back, spec section 7).
5. **`pts_total_limit` in the world.** Every launch draws an optional limit; `readPollInputs` answers with it, so the
   world reaches `differenceTooLong` and the reset. `Limits.small` keeps its slice of 2; the limit is drawn small enough
   (2–6) that 1 in 3 of the long runs reaches a reset.
6. **Liveness is re-proved, not trailed.** M1b's `LInv` and measure (git `b79570ff49`) are reworked for the M2a queue
   and the M2b world. `Quiescent` also stops the extension's core (no more extension launches; its running poll ends),
   so liveness is about the app's core with a finite number of foreign writes, each handled by one rejection and one
   poll. `bound` gains the reset (its dialogs pages and the follow-up difference) and one extra poll per extension
   write before quiescence. If a theorem cannot be closed, it trails only with the owner's sign-off, recorded as a
   ruling (owner decision 4 allows liveness to trail; this plan aims not to use it).
7. **The legacy inputs in the world** are environment choices: `customAdded` (a custom operation that writes nothing
   to the account domain), `barrierAdded`/`barrierRemoved` (the probe answered by the world), `prebuiltAdded` (a replay
   that writes nothing to the account domain in this world). They are reachable so that the queue's placement rules
   are covered by the theorems, not only by `#guard`s.
8. **The server-controlled key.** `ios_lean_sync_core` in the app configuration (the owner confirmed the name), read where the Debug flag is read today (`accountWithId`, in the transaction that reads the app
   configuration), in every build; the Debug Settings row becomes a three-way override (`nil` follows the key; `true`,
   `false` force), DEBUG only. Absent or false: the old path. It applies at the next launch, like the Rust engine's
   kill switch. The extension reads the same stored app configuration in `standaloneStateManager`. A launch on either
   path reads what the other wrote (the flip test, extended to the extension in Task 8).
9. **The recorder records structure, never content.** A ring buffer of the last 4096 inputs per manager, each the
   input's structured part (tokens, spans, kinds, states, error codes) with stable ids in place of handles; no message
   text, no peer names, no media. Debug Settings exports it as JSON for a bug report. A replay test feeds a recording
   to `step` at `H := Unit` (the core never inspects `H`) and gets the recorded effects, which pins determinism.
10. **The deferred minors are fixed first in Part B** (Task 6), each RED→GREEN: the executors that return without
    answering (feed `.rejected(found: nil)`); the clamped negative fields (assert in DEBUG, carry them signed across);
    the foreground read for non-primary accounts (feed `storeChanged` after the app's foreground for every account the
    app runs, not only the presence-holding one). M1b's six deferred minors (the owner's list, 2026-10-28; M1b's ledger
    is not in the repo): #2 (`afterHoleKeepsBothGaps`) was fixed in M2a; the rest go where their code is:
    - **M1b-1** `worldRun` quiesces with fuel `bound`, so `quiescentSteps ≤ bound` (`WorldTests.lean:83`) cannot fail;
      the real check is `terminalB` inside `synced`. Task 5 quiesces with `2 · bound + 1`, so the assertion checks
      something, and `run-world.sh` reports the ratio.
    - **M1b-3** a push before `launched` queues a batch that then becomes a getState poll; Swift drops pushes before the
      first `reset()` (Q8), and neither the world nor the host feeds one. Task 1 pins the machine's behaviour with a
      `#guard` and says at `onPushed` that the host never feeds it (no behaviour change).
    - **M1b-4** the world keeps pushes while the core is down and delivers them after launch; the app loses them before
      its sink is registered; both converge through the launch's poll. Task 3 adds the line to `SyncCore/CLAUDE.md`'s
      world assumptions, with the second writer's.
    - **M1b-5** `Proofs/Account/Step.lean` is in both `SyncCoreProofsCheck` and `ModelProofsCheck` on purpose (the app
      build's check needs its own copy). Task 12 says so in a comment at both targets, so nobody deduplicates it.
    - **M1b-6** no CI job runs the Lean tests, the proofs or the TelegramCore suites: Task 12.
11. **Device builds and real accounts are the owner's step.** Agents build `release_arm64` (signed, development
    profile) and measure size from it; installing on a device, the real-account sessions and the on-device start-up
    measurement are done by the owner (or a tester) with a written checklist, Task 11's output.
12. **Telegram-Mac.** `generate-swiftpm.sh` already produces the core's SwiftPM target. Task 11 builds it with
    `swift build` on macOS for the M2b module list; wiring it into Telegram-Mac's repository is the owner's (that repo
    is not here).
13. **Red windows.** Task 1 changes the machine and `Proofs/Account/Step` together (`SyncCoreProofsCheck` runs on every
    app build). Tasks 2–3 change the world; `ModelProofsTest` is red from Task 2's commit to Task 4's (safety) and
    Task 5 closes liveness. Task 2's and 3's gates exclude `ModelProofsTest`, as M2a's Task 2 did.

## Global Constraints

M2a's Global Constraints hold unchanged (Lean v4.34.1; linked-module rules; proof-friendly code; only `propext`,
`Classical.choice`, `Quot.sound`, no `native_decide`, `sorry` only in `Proofs/Trailing.txt`; every Spec function called
from `Budget/probe.c`; behaviour is today's, deviations are ledgered rulings; `Sources/State/` changes update
`docs/state-sync.md` in the same commit; TelegramCore never imports UIKit; no external download without a checksum;
Swift warnings are errors; the Swift 6.4 capture rule; the old path byte-for-byte; the commit trailer; commit, never
push; the executor runs Bazel, subagents never do). In addition:

- "We never abandon syncing or message history loading" (logout only), and **the notification extension never resets
  the account**: a theorem from Task 4, and a test on the core target from Task 7.
- The recorder never holds message content or names (decision 9; root `CLAUDE.md`, "Error Handling").
- The key defaults to off; nothing in this plan turns the core on for anyone who has not set the key or the Debug
  override.

## Review Focus

1. **Two cores on one store.** The app's core and the extension's core never write on a stale base: every commit's
   guard rejects a plan decided against a state the other changed, and the rejected core reads the stored state and
   polls. Pinned: Task 4 `agrees_always` over the two-core world, Task 8's truth sessions with a second writer.
2. **The extension never resets** under any answer, error or budget expiry. Pinned: Task 4
   `extension_never_resets`, Task 7 `testExtensionTooLongEndsWithoutAReset`.
3. **The budget ends the extension cleanly**: no request starts after `budgetExpired`, a commit in flight either
   applies whole or not at all, and the next launch (of either process) starts from a consistent store. Pinned: Task 7
   `testBudgetExpiryMidCommitLeavesAConsistentStore`.
4. **The key and the override** select the path at launch only; a flip between launches, including one where the
   extension ran on the other path in between, ends exact. Pinned: Task 8's flip sessions.
5. **The recorder's privacy**: no field of a recorded input carries text, names or media. Pinned: Task 10
   `testRecordingHoldsNoContent`.
6. **A commit an executor cannot carry out** answers the core (a rejection), never leaves it waiting. Pinned: Task 6.

## Before Task 1

- Merge `origin/master` into `refactor/state-sync` (M2a merged `a06f447b75` on 2026-10-28; the server API keeps moving)
  and run the debug app build.
- Baseline, on that tree, both targets: `run-make.sh test`, `run-core-tests.sh`, the four truth gates on the core target
  (`run-truth-parallel.sh`), `run-world.sh 1 20000` (`WORLD_SHAPE=account WORLD_LIMITS=small`), `run-model-diff.sh 1
  1000`, `verify-matrix.sh`. Keep the release `.ipa` for Task 11's size comparison (`build-input/lean-m2b-baseline-release-sim.ipa`).

## File Structure

| Path | Change |
|---|---|
| `SyncCore/SyncCore/Account/Boundary.lean` | `PolicyKind`, `Policy.kind`; `Input.budgetExpired` |
| `SyncCore/SyncCore/Account/Step.lean` | the extension's rows (decision 3) |
| `SyncCore/SyncCore/Tests/AccountTests.lean` | `#guard`s of the extension's rows |
| `SyncCore/Model/Store.lean` | holes; the reset's write |
| `SyncCore/Model/World.lean`, `Model/Run.lean` | the limit, the reset's answers, the second core, the legacy choices |
| `SyncCore/Proofs/Account/Step.lean` | the structural lemmas over the new rows |
| `SyncCore/Proofs/World/*.lean` | safety, `extension_never_resets`, liveness |
| `SyncCore/Proofs/Trailing.txt` | emptied |
| `SyncCore/Bindings/Spec.lean` | `PolicyKind`, the new input |
| `Sources/State/Core/SyncCoreHost.swift`, `SyncCoreExecutors.swift`, `SyncCoreContent.swift` | Task 6's fixes; the extension's executors; the recorder |
| `Sources/State/Core/SyncCoreRecorder.swift` | new: the ring buffer and its JSON |
| `Sources/Account/Account.swift` | the key; `standaloneStateManager(…, useLeanSyncCore:)` |
| `Sources/State/StateSyncDebugSettings.swift` | the override (existing `Bool?` keeps its meaning: nil follows the key) |
| `submodules/DebugSettingsUI/Sources/DebugController.swift` | three-way row; "Export sync recording" |
| `Telegram/NotificationService/Sources/NotificationService.swift` | passes the key's choice to `standaloneStateManager` |
| `Tests/StateSync/TruthServer/*` | the second writer between steps |
| `.gitlab-ci.yml`, `build-system/Make/` | the proofs and core-target job |

---

## Part A: the world and its theorems

### Task 1: The extension's policy in the machine

**Files:** Modify `Boundary.lean`, `Step.lean`, `Host.lean` (`initial` takes the policy as today), `AccountTests.lean`,
`Proofs/Account/Step.lean`.

**Interfaces:**
- Produces: `inductive PolicyKind | mainApp | notificationExtension`; `Policy.kind : PolicyKind := .mainApp`;
  `Input.budgetExpired`; under `.notificationExtension` the rows of decision 3. `Request.difference` carries the date
  rule as a field (`maxDate : Bool`), and `WritePlan` a `keepStoredDate : Bool`, so the host performs them without
  reading the policy.

- [ ] **Step 1: The failing tests.** `#guard`s: `extensionTooLongEndsDone` (a `differenceTooLong` answer → `status
  idle`, no `waitBeforeReset`), `extensionAsksWithMaxDate`, `extensionKeepsStoredDate` (the plan's flag),
  `extensionNoInnerStateIsDone` (no `getState`), `extensionDispatchesNothing`, `extensionChainEndsWithoutWaiting`,
  `budgetStopsNewRequests` (after `budgetExpired`, a retry timer firing starts nothing), `mainAppUnchanged` (every M2a
  `#guard` at `.mainApp`, run as is).
- [ ] **Step 2: Run them.** `bazel build //submodules/TelegramCore/SyncCore:SyncCoreLeanTests`. Expected: FAIL (no
  `PolicyKind`).
- [ ] **Step 3: Implement** the rows; extend `Proofs/Account/Step.lean` (`step_wellFormed`, `step_ignores_unknown_token`,
  `step_tokens_fresh` over the new rows), plus `extension_step_never_resets`. M1b-3: `#guard pushBeforeLaunchQueuesABatch`
  pins today's machine behaviour, and `onPushed`'s doc comment says the host never feeds a push before `launched` (Q8): under `.notificationExtension` no step
  emits `waitBeforeReset` or `resetAccount` (the machine-level half of decision 2's theorem).
- [ ] **Step 4: Run** `SyncCoreLeanTests`, `SyncCoreProofsCheck`, `ModelLeanTests`, the host tests, the debug app
  build, AxiomCheck. Expected: green; `ModelProofsTest` green (the world still uses `.mainApp`).
- [ ] **Step 5: Commit** `Lean sync core M2b: the extension's policy in the machine`.

### Task 2: Holes, the limit and the reset in the world

**Files:** Modify `Model/Store.lean`, `Model/World.lean`, `Model/Run.lean`, `Model/Tests/*`, `Model/Translate.lean`.

**Interfaces:**
- Produces: `Store.holes : List (PeerId × Range)`; `Store.resetTo (dialogs) (pts)` (decision 4); the world's
  `readPollInputs` answers the launch's drawn limit (decision 5); `waitBeforeReset` is a timer; `resetAccount` sends
  `getDialogs`/`getPinnedDialogs` through the network (failures transient, as every request) and commits the reset's
  write when answered; `Agrees` is redefined outside holes.

- [ ] **Step 1: The failing tests.** `WorldTests`: `aLongGapResets` (a seed whose gap passes the limit reaches
  `resetAccount` and ends with the store's pts at the server's), `theResetLeavesHolesBelowEachTop`,
  `aMessageCreatedAfterTheReplyIsBroughtBack` (the ghost tail), `noLimitNeverResets`.
- [ ] **Step 2: Run them.** `ModelLeanTests`: FAIL (no holes, no limit).
- [ ] **Step 3: Implement**; `run-world.sh` gains `WORLD_LIMIT=none|draw` (default draw).
- [ ] **Step 4: Run** `ModelLeanTests`, `WorldRunTests`, `run-world.sh 1 20000` (account shape, small limits). Expected:
  every seed ok, and the count of seeds that reset logged (decision 5's 1 in 3, ±10%; a lower rate means the draw is
  wrong). `ModelProofsTest` red from here to Task 4 (decision 13).
- [ ] **Step 5: Commit** `Lean sync core M2b: the world reaches the reset`.

### Task 3: The second core and the legacy inputs in the world

**Files:** Modify `Model/World.lean`, `Model/Run.lean`, `Model/Tests/WorldTests.lean`.

**Interfaces:**
- Produces: `World.ext : Option (State Unit)` under `{ kind := .notificationExtension }`, with its own requests,
  timers, `launchExtension`/`killExtension`/`expireBudget` choices; its commits go to the same store, guarded. The app's
  core hears `storeChanged` with the stored state on `foreground` (a new choice) and after any rejection. The legacy
  choices of decision 7.

- [ ] **Step 1: The failing tests.** `extensionAndAppBothEndAtTheServer`, `aPushAfterTheExtensionWroteIsRejectedThenPolls`
  (Review Focus 1), `theExtensionNeverResets` (a seed driven past the limit while only the extension runs),
  `customAndBarrierKeepTheirPlace` (a barrier probes only when alone, Q7).
- [ ] **Step 2: Run them.** FAIL (no second core).
- [ ] **Step 3: Implement**; `SyncCore/CLAUDE.md`'s world paragraph gains the second core and M1b-4 (the world keeps
  pushes across a kill, the app loses them; both converge through the launch's poll).
- [ ] **Step 4: Run** `ModelLeanTests`, `run-world.sh 1 20000`. Expected: every seed ok; log how many seeds reach a
  rejection by the extension's write (at least 1 in 10).
- [ ] **Step 5: Commit** `Lean sync core M2b: a second writer and the legacy inputs in the world`.

### Task 4: Safety over the M2b world, and `extension_never_resets`

**Files:** Modify `Proofs/World/Commit.lean`, `Invariant.lean`, `Safety.lean`, `ServerLaws.lean` (the dialogs answers'
law: a listed top is the chat's current top); create `Proofs/World/Extension.lean`.

- [ ] **Step 1:** The theorems of spec section 7 as Lean statements over the M2b world: `pts_monotone` (per core and
  for the store), `agrees_always` (outside holes), `deletes_only_known` (with the ghost-tail disjunct),
  `extension_never_resets` (`w.ext` steps never commit a reset's write). `ModelProofsTest` fails (red since Task 2).
- [ ] **Step 2: Prove** them; `Inv` gains the two-core coupling (each core's projection is either the store's state or
  a state the store has moved past, and a commit decided on a moved-past state is guarded by it).
- [ ] **Step 3: Run** `ModelProofsTest`, `SyncCoreProofsCheck`, AxiomCheck (record the theorem counts). Expected:
  green, `sorry` only in the three trailing liveness theorems.
- [ ] **Step 4: Commit** `Lean sync core M2b: safety with two writers and the reset; the extension never resets`.

### Task 5: Liveness over the M2b world

**Files:** Modify `Proofs/World/LivenessInvariant.lean`, `Liveness.lean`, `Proofs/Trailing.txt`; start from git
`b79570ff49` (M1b's `LInv`, measure, 2,780 lines).

- [ ] **Step 1:** `Quiescent` per decision 6; `World.bound` with the reset's pages and the extension's writes; the
  three theorems' statements (they exist, with `sorry`).
- [ ] **Step 2: Prove** `terminal_synced`, `quiescent_bounded`, `synced_reachable`: rework `LInv` for queue entries
  (event deliveries, the poll's read, the chain's end), the reset, and a projection behind the store after a foreign
  write; the measure gains the reset and the pending foreign writes.
- [ ] **Step 3: M1b-1.** `worldRun` quiesces with `2 · bound + 1` fuel, so `WorldTests`' `quiescentSteps ≤ bound` can
  fail (RED: a mutant `bound` of 1 makes it fail; it did not before).
- [ ] **Step 4: Run** `ModelProofsTest`, AxiomCheck; `run-world.sh 1 20000` with the largest `quiescentSteps / bound`
  recorded (M2a: 807 against 133,280). Expected: green, `Trailing.txt` empty.
- [ ] **Step 5: Commit** `Lean sync core M2b: liveness with the reset and a second writer`.

## Part B: shipping

### Task 6: M2a's deferred minors (and M1b's that remain)

**Files:** `SyncCoreExecutors.swift`, `SyncCoreContent.swift`, `SyncCoreHost.swift`, `Tests/StateSync/LeanSyncCoreHostTests.swift`,
`docs/state-sync.md`.

- [ ] **Step 1: The failing tests** (core target): `testACommitWithoutItsGuardIsRejectedNotDropped` (a plan missing its
  basis or source, built by a test seam, → `rejected(nil)` fed, a poll follows; today the head waits forever),
  `testANegativeStoredFieldIsCarriedAsIs` (a stored `seq` of -1 round-trips and the difference applies),
  `testASecondaryAccountReadsTheStoreOnForeground`.
- [ ] **Step 2: Run** `run-core-tests.sh LeanSyncCoreHostTests`: FAIL.
- [ ] **Step 3: Fix** each at its cause (negative fields: `Int64` in the boundary's states, a binding change in Task 1's
  spec if Part A has landed, else here with `Spec.lean`); `docs/state-sync.md` says what changed.
- [ ] **Step 4: Run** both targets; 20-run loop if an ordering changed.
- [ ] **Step 5: Commit** one per fix (`Lean sync core M2b: <what was wrong>`).

### Task 7: The notification extension on its own core

**Files:** `Sources/Account/Account.swift` (`standaloneStateManager(…, useLeanSyncCore:)`), `AccountStateManager.swift`
(`standalonePollDifference` forwards to the host on the core path), `SyncCoreHost.swift`/`SyncCoreExecutors.swift`
(the extension's executors: the `stateView` wait, inline channel resets, no dispatch, `budgetExpired` from the
extension's deadline), `NotificationService.swift`, `Tests/StateSync/NotificationExtension*`, `docs/state-sync.md`.

**Interfaces:** Consumes Task 1's `PolicyKind` across the bindings. Produces `standaloneStateManager(…,
useLeanSyncCore: Bool = false)`; the extension's `standalonePollDifference()` keeps its `Signal<Bool, NoError>`.

- [ ] **Step 1: The failing tests** (core target): the three extension suites run on the core path (they call
  `standalonePollDifference()` on `StateSyncFixture.makeStateManager`'s manager, which follows `LEAN_SYNC_CORE`; on the
  core path that call runs a poll under `.notificationExtension`, as `standaloneStateManager`'s manager will), plus
  `testExtensionTooLongEndsWithoutAReset`, `testBudgetExpiryMidCommitLeavesAConsistentStore`.
- [ ] **Step 2: Run them**: FAIL (the extension still takes the old path).
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** both targets whole; the extension suites' request names and outcomes equal the old path's.
- [ ] **Step 5: Commit** `Lean sync core M2b: the notification extension runs its own core`.

### Task 8: Truth sessions with a second writer

**Files:** `Tests/StateSync/TruthServer/TruthSession.swift` (a step `extensionPoll`: a standalone manager on the same
Postbox polls once, on its own path or the other), `TruthFlipTests.swift`, `run-truth*.sh`.

- [ ] **Step 1: The failing test.** `TruthSecondWriterTests.testSessionsWithExtensionPollsEndExact` (seeds 1–200,
  extension polls drawn between steps).
- [ ] **Step 2: Implement**; the flip test also flips the extension's path independently of the app's.
- [ ] **Step 3: Run** on both targets: the new test, then the four gates with the second writer on (`TRUTH_EXTENSION=1`)
  through `run-truth-parallel.sh`, and the flip at 2000 seeds. Expected: every seed exact.
- [ ] **Step 4: Commit** `Lean sync core M2b: truth sessions with the extension writing between steps`.

### Task 9: The server-controlled key

**Files:** `Account.swift`, `StateSyncDebugSettings.swift`, `DebugController.swift`, `NotificationService.swift`,
`Tests/StateSync/PtsTotalLimitDebugOverrideTests.swift` (the coding tests), `docs/state-sync.md`, `Sources/State/CLAUDE.md`.

- [ ] **Step 1: The failing tests.** `LeanSyncCoreKeyTests`: absent → off; `true`/`1`/`"true"` → on; `false` → off;
  the override's `true`/`false` win over the key in DEBUG and are ignored in release (a `#if DEBUG` seam the test
  sets); the extension resolves as the app does from the same stored configuration.
- [ ] **Step 2: Implement** (decision 8; parse as `mtproto_engine_rust_disabled` does).
- [ ] **Step 3: Run** both targets; the debug and release app builds.
- [ ] **Step 4: Commit** `Lean sync core M2b: the server-controlled key`.

### Task 10: The input recorder

**Files:** create `Sources/State/Core/SyncCoreRecorder.swift`, `Tests/StateSync/SyncCoreRecorderTests.swift`; modify
`SyncCoreHost.swift`, `DebugController.swift` ("Export sync recording", DEBUG and the key's testers).

- [ ] **Step 1: The failing tests.** `testReplayingARecordingReproducesTheEffects` (a truth session recorded, replayed
  through `step` at `H := Unit` via the model bindings, effects equal), `testRecordingHoldsNoContent` (Review Focus 5:
  the JSON of a session with messages and names contains none of their strings), `testTheRingKeepsTheLast4096`.
- [ ] **Step 2: Implement** (decision 9). Record on the queue, before `step`; the cost per input measured (target:
  under 1 µs at `-Onone`, noted in the ledger).
- [ ] **Step 3: Run** both targets.
- [ ] **Step 4: Commit** `Lean sync core M2b: the host records its inputs`.

### Task 11: Production builds, the budget, Telegram-Mac

- [ ] **Step 1:** `release_sim_arm64`, `-Osize`/WMO and `release_arm64` (signed, development) builds of the tree.
- [ ] **Step 2: Size.** The stripped `TelegramCoreFramework` of the device build against the same tree built with the
  core's sources stubbed out (M0's method, which M2a deferred): the core's share under 524,288 bytes, or the ledger says
  why; also against `lean-m2b-baseline-release-sim.ipa`.
- [ ] **Step 3: Start-up.** A DEBUG log line from `LeanSyncCore.ensureInitialized()` with its duration; the checklist
  for the owner's device session records it (budget 1 ms).
- [ ] **Step 4: The device checklist** (`docs/superpowers/plans/2026-10-28-lean-sync-core-m2b/device-checklist.md`): the
  key set for a test account, the app and the notification extension on the core, a long offline gap that resets, a
  kill during a poll, the switch off and on again, start-up and memory noted, the recording exported. The owner runs it.
- [ ] **Step 5: Telegram-Mac.** `generate-swiftpm.sh`, then `swift build` of the generated package on macOS; record the
  result. Wiring into Telegram-Mac is the owner's (decision 12).
- [ ] **Step 6: Commit** `Lean sync core M2b: production builds and the device checklist`.

### Task 12: CI for the proofs and the core target

**Files:** `.gitlab-ci.yml`, `build-system/Make/` (as `build-system/Make/CLAUDE.md` says jobs are added).

- [ ] **Step 1:** A job on the tart VMs that runs the host tests (`//third-party/lean-runtime/...
  //submodules/TelegramCore/SyncCore/...`, which include `ModelProofsTest`) and `Make.py test --target
  //submodules/TelegramCore:TelegramCoreTestsLeanSyncCore`, on merge requests that touch `SyncCore/`,
  `Sources/State/` or `Tests/StateSync/`. Every download it adds carries a checksum (root `CLAUDE.md`).
- [ ] **Step 2: M1b-5.** A comment at `SyncCoreProofsCheck` and `ModelProofsCheck` in `SyncCore/BUILD`: both list
  `Proofs/Account/Step.lean` on purpose (the app build's check needs its own copy); do not deduplicate.
- [ ] **Step 3:** Run the job once on a branch pipeline; record its duration.
- [ ] **Step 4: Commit** `Lean sync core M2b: CI runs the proofs and the core target` (closes M1b-6).

### Task 13: Gates, notes, the review

- [ ] **Step 1:** The whole matrix (M2a Task 9 Step 4's, plus Task 8's gates and the flip), the 20-run loop on the
  core target, the app on the simulator with the key (both processes: a notification arriving while the app is killed,
  then the app opened).
- [ ] **Step 2: Notes.** `docs/state-sync.md` (the extension's core path, the key, the recorder), `Sources/State/CLAUDE.md`,
  `SyncCore/CLAUDE.md` (what the world reaches now; liveness; the second core), the project memory.
- [ ] **Step 3: The final review** (fresh reviewer, this plan's Review Focus verbatim, every `Ruling:` line); one fix
  pass for Critical and Important; minors to the ledger.
- [ ] **Step 4:** The report: rulings with their costs, deferred minors, the owner's device checklist result. M2 is
  then offered for master (owner decision 6).

## After M2b: M3's list

Channels (spec 6.2): channel polls, resets and view polls as the core's own decisions instead of legacy effects;
`ChannelResetCoordinator` and the extension's inline channel resets move into the core; the world gains channels
(`Shape` with channels, `channelDifferenceTooLong`, CHANNEL_PRIVATE as a domain removal); the proofs extend per domain.
