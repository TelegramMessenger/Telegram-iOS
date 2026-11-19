# Lean sync core M2a — handoff (2026-10-27, ~16:20)

Read this first. You do not have the previous agent's memory or scratchpad; everything the work needs is in the repo:
this file, `ledger.md` beside it (the execution record, with every ruling), the two draft patches beside it, the plan
`docs/superpowers/plans/2026-10-27-lean-sync-core-m2a.md` and the spec
`docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`.

## Where the work stands

Branch `refactor/state-sync` (pushed to origin at the owner's request; it carries M0, M1a, M1b and M2a, none of which is
on master). **M2 lands on master only after M2b** (owner decision 6): do not merge into master, do not offer to.

M2a is being executed natively (superpowers:executing-plans; the owner said "Yes, proceed native"). Tasks 5 and 6 were
merged into one task (ruling in the ledger).

| Task | State | Commits |
|---|---|---|
| Before | master merged in, plan written | `85a246791a`, `3ed79b101d`, `065f2eec89`, `d4898aa034` |
| 1 Generator: applied types, collisions, keyword escaping | complete | `0af8d247fa` |
| 2 The account machine runs today's whole queue | complete | `7e772282ec` |
| 3 The world's theorems about the new step | complete | `eb126fc808` |
| 4 The account machine's bindings | complete | `6688f7fcf2` |
| (tool) truth sessions on several simulators | committed | `ee765cea7e` |
| 5+6 The Swift host runs the core path | complete | `a1cde681d6` |
| (fix) the fixture's close waits for the account manager's queue | committed | `0e15a8d0ab` |
| 7 Every suite on the core target | **in progress** (see below) | — |
| 8 Truth gates on the core path, the flip | **drafted, uncompiled**: `task8-draft.patch` | — |
| 9 The Debug Settings flag, the app, the matrix, notes | **drafted, uncompiled**: `task9-draft.patch` | — |
| Final whole-branch review, report | not started | — |

## Resuming

1. On the new machine, check out `refactor/state-sync` in a worktree. If submodule directories are empty, initialise
   them (`git submodule update --init` for the ones the build needs). The build needs `build-input/bazel-9.2.0-darwin-arm64`
   (see `versions.json`) and the codesigning password (root `CLAUDE.md`, "Build").
2. Recreate the git-ignored execution workspace, so the executing-plans scripts find their ledger:
   `mkdir -p .superpowers/sdd/2026-10-27-lean-sync-core-m2a && cp docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/handoff/ledger.md .superpowers/sdd/2026-10-27-lean-sync-core-m2a/progress.md`.
   Its first line names the plan; tasks with a `Task N: complete` line are done. Append to it as you go and copy it back
   into `handoff/ledger.md` before you stop.
3. Run `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` once (it resolves the Bazel
   configuration the other scripts' command lines rely on), then continue with Task 7.

## Task 7: what is verified, what remains

Verified on the core target (`//submodules/TelegramCore:TelegramCoreTestsLeanSyncCore`, `LEAN_SYNC_CORE=1`):
- the whole target at `a1cde681d6`: 829 tests, 3 skipped, 3 failures, all in master's two allowed `AppLogEventPrivacyTests`
  cases. No core-path failure was found, so Step 2 had nothing to fix. The old target runs the same 829 (13 skipped:
  the 10 core-only `LeanSyncCoreHostTests` among them).
- the 20-run loop (`docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-loop.sh 1 20 <out>`):
  - attempt 1 void: a run hit Bazel's 300 s test timeout under load, and the script counted it as a pass (fixed);
  - attempt 2: runs 1–17 passed; run 18 crashed in `HistoryFillReconciliationTests`, which builds no state manager:
    a race in `StateSyncFixture.close()` (it removed its directory while the account manager's queue still held a write).
    Fixed with a RED/GREEN test in `0e15a8d0ab`;
  - attempt 3, at `0e15a8d0ab` (830 tests now): runs 1–5 passed, then stopped for this handoff.

**Remaining:** run the loop again from run 1 to 20 on the current tree (about 1–1.5 h), then
`task-done … 7 a1cde681d6 -- bash docs/superpowers/plans/2026-10-27-lean-sync-core-m2a/run-core-tests.sh` and ledger it.
Each run's suite takes 75–220 s depending on machine load, against the 300 s default timeout: run nothing heavy
beside it (no truth simulators). A run that fails for a reason outside the core path is investigated to its cause, as
run 18 was.

## Task 8: the truth gates on the core path, the flip

`handoff/task8-draft.patch` (applies to HEAD, `git apply`): `StateSyncFixture.makeStateManager(…, useLeanSyncCore:)`
(default the target's), which also moves `static let useLeanSyncCore` out of `makeStateManager`'s doc comment (a doc slip
in `a1cde681d6`); `TruthSessionDriver(…, flipsImplementation:)` with `launchCount` (each launch after the first takes
the other path; `converge()`'s relaunch flips too); `run-truth.sh`'s `TRUTH_TARGET`; the new
`TruthServer/TruthFlipTests.swift` (`testSessionsThatFlipAtEveryLaunchEndExact`, seeds 1–200, `TRUTH_FLIP_SEEDS=a-b`
overrides). Not compiled: follow the plan's steps (RED: the test without the driver change does not compile).

The four gates on the core path, with `run-truth-parallel.sh` (`docs/superpowers/plans/2026-10-25-state-sync-truth-server/`):
```
bash …/run-truth-parallel.sh snapshot build-input/truth-bundle-core-<sha> TelegramCoreTestsLeanSyncCore
TRUTH_SHAPE=small TRUTH_TIMING=instant bash …/run-truth-parallel.sh run build-input/truth-bundle-core-<sha> 1 5000 <out> 250 4
#   then small jitter 1-2000 (chunk 250), large 1-2000 (chunk 125), large jitter 1-300 (chunk 75)
```
The snapshot reads the launcher's `TEST_ENV` (`LEAN_SYNC_CORE=1`); `TRUTH_EXTRA_ENV=STATE_SYNC_LOG=1` shows the State
log, where the core path logs `SyncCoreHost: chain ended, pts …, taken …` (checked on one seed: the core path runs).
Already done on the core path (snapshot of `0e15a8d0ab`): small seeds 1–1000, all ok. Small seeds 1–500 run in parallel
gave the serial run's results seed for seed, which is how the runner was validated.

The baseline they are compared with (legacy path, tree `3ed79b101d`): every seed `ok` in all four gates (small
1–5000: 20 chunks failing=0, two seed lines split by XCTest's own output; small jitter 1–2000; large 1–2000; large jitter
1–300). Expected on the core path: all ok. A jitter seed that fails only in parallel is re-run serially
(`TRUTH_TARGET=TelegramCoreTestsLeanSyncCore bash …/run-truth.sh <seed> <seed> <out>`) before it is called a regression.

Then the flip at scale: `TRUTH_FLIP_SEEDS=1-2000` on the legacy target (the flip test through the parallel runner needs
`TRUTH_TEST=TruthFlipTests/testSessionsThatFlipAtEveryLaunchEndExact`; its summary line is `TRUTH flip summary`, not the
runner's `TRUTH summary`, so read the chunk logs or run it with `run-filter`-style bazel and `--test_env`).

## Task 9: the flag, the app, the matrix, notes

`handoff/task9-draft.patch`: `StateSyncDebugSettings.useLeanSyncCore: Bool?` (old data decodes as nil) and
`StateSyncDebugSettingsCodingTests.testUseLeanSyncCoreRoundTripsAndDefaultsToNil`; `accountWithId` reads it under
`#if DEBUG` in the transaction that reads the app configuration and passes it through `Account.init(…, useLeanSyncCore:)`
to `AccountStateManager`; Debug Settings ▸ "Lean sync core [Restart App]" (`DebugController`, stable id 114, section
`videoExperiments2`, after "Difference limit", DEBUG only). Not compiled.

Remaining, as the plan's Task 9 says: RED/GREEN for the coding test; the app on the simulator (agents install only on the
"iPhone 18 Pro" simulator; whole-`.app` copy, root `CLAUDE.md`), the switch on, `/ticker_shared` from the Widget Bot (test
servers) reaching the open chat, the app killed and relaunched with a message in between, the switch off, the same;
screenshots and the core path's State log lines; the verification matrix
(`docs/superpowers/plans/2026-10-26-lean-sync-core-m0/verify-matrix.sh`, the core target, `run-world.sh 1 20000` with
`WORLD_SHAPE=account WORLD_LIMITS=small`, `run-model-diff.sh 1 1000`); the size check of the stripped
`TelegramCoreFramework` against the baseline release `.ipa` — that `.ipa` (`build-input/lean-m2a-baseline-release-sim.ipa`)
was on the old machine only: rebuild `release_sim_arm64` at `3ed79b101d` in a separate worktree, or compare with the M0
numbers the plan cites (core share 255,264 bytes, budget 524,288); notes: `Sources/State/CLAUDE.md` (the flag, the core
target in "Behaviour is pinned"), `SyncCore/CLAUDE.md` (the host, the bindings, what the world reaches now),
`docs/state-sync.md` ("The core path" exists since `a1cde681d6`; add the flag).

## Final review and report

After Task 9: `superpowers:subagent-driven-development/scripts/review-package PLAN MERGE_BASE HEAD` (merge base: the commit
before M2a's first, `3ed79b101d`), a fresh reviewer on the most capable model with the plan's Review Focus verbatim and a
pointer to the ledger's `Ruling:` lines; one fix pass for Critical/Important (each RED→GREEN, suite green); minors to the
ledger as deferred. The final report lists **"Rulings I made"** (every `Ruling:` line of the ledger, in order, each with
its cost if wrong) and **"Deferred minors"**. Do not present the finishing-a-development-branch menu (owner decision 6).

## Owner rules that are not in the repo's CLAUDE.md

- Commit, but push only when the owner asks (this push was asked for). Never checkout, restore, reset or stash over
  work in progress; never a bare `git stash`.
- The agent that runs the plan runs every Bazel build itself; subagents never build.
- "We never abandon syncing or message history loading" (logout only); the notification extension never resets the
  account.
- Owner decision 4: safety theorems may not trail; a liveness theorem may, listed in `Proofs/Trailing.txt` with its
  gap. No `native_decide`; only `propext`, `Classical.choice`, `Quot.sound`.
- Commit trailer: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Use they/them for people.

## Tools and pitfalls met in this session

- `run-core-tests.sh [CLASS …]`: the core target by class. `run-core-loop.sh`: the 20-run check (a run passes on the
  total after `Test Suite 'All tests'` with only the allowed failures). `run-truth-parallel.sh`: truth sessions on up to
  four simulators from a snapshot, independent of the worktree once taken.
- The worktree must not change while a Bazel-based loop or truth run uses it (each chunk rebuilds from it); the
  snapshot runner exists to avoid that.
- `pkill -f 'xctestrunner+/ios_test_runner'` also matches Bazel's own test runner: kill the parallel runner by its
  script name instead. `simctl bootstatus -b` can wait for good on a loaded machine (the runner now gives it 300 s).
- Bazel's test logs are read-only: remove an old copy before copying a new one.
- The machine was heavily loaded by other sessions (load average up to 460); suites ran up to 2× slower.
- In zsh, a word starting with `=` expands to a command path (`echo =lake`); a `cd` persists in the shell between
  commands, and Bazel run from the wrong directory uses another workspace.
- `ModelProofsTest`, `SyncCoreProofsCheck`, `ModelLeanTests`, `SyncCoreLeanTests` are build checks: "(cached) PASSED"
  is the wrapper's result; the module build is the check. AxiomCheck at HEAD: 314 and 1213 theorems, `sorry` only in
  `terminal_synced`, `quiescent_bounded`, `synced_reachable`.
