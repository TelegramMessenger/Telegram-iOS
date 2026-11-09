# State Sync Stage 4 (Operation Queue and Collaborators) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 4 of the behaviour-preserving state-sync refactor, spec section 3:
- the operation queue as a unit-tested value type with the spec's operation names;
- the event hub and the channel reset coordinator out of `AccountStateManager.Impl`;
- one getDifference attempt for the app and the notification extension, named by a `DifferencePolicy`;
- one end of a poll cycle;
- one runner per operation kind, and the one always-inline queue hop made a direct call.

**Architecture:**
- **Q1:** `struct StateOperationQueue` (`Sources/State/Sync/StateOperationQueue.swift`) owns the operations array and
  every placement and completion rule; `Impl` keeps starting operations, its queue hops and its id counter.
- **E1:** `final class AccountStateEventHub` (`Sources/State/AccountStateEventHub.swift`) owns the event pipes, the
  subscriber contexts and the `processEvents` fan-out; `AccountStateManager`'s public accessors forward unchanged.
- **E2:** `final class ChannelResetCoordinator` (`Sources/State/ChannelResetCoordinator.swift`) owns the asynchronous
  channel resets; its flags are `differenceChainEnded` and `allChannelsDone`, and it reports the cycle's end through
  `cycleEnded`.
- **D1:** `enum DifferencePolicy` (`.mainApp`, `.notificationExtension`) and `Impl.fetchAndApplyDifference(policy:)`
  (`Sources/State/Sync/DifferencePolicy.swift` + `AccountStateManager.swift`) serve both pollers.
- **D2:** `finishPollCycle` is the only place `isUpdating` goes false.
- **Q2:** the operation kinds take the spec's names (`fetchDifference`, `batchUpdates`, `gapWait`, `processBatch`,
  `stateBarrier`, `dispatchEvents`, `replayPrebuilt`, `custom`); `gapWait` has no payload; the gap-wait timeout is an
  init parameter.
- **N1, N2:** `Impl` becomes internal, and each `startFirstOperation()` case body moves into a `run<Kind>` method in
  `AccountStateManager+<Kind>.swift`; `startFirstOperation()` is a dispatcher.
- **N3:** `addOperation`'s `queue.async`, which always runs inline, becomes a direct call with
  `assert(queue.isCurrent())` (spec 3.2).

**Tech Stack:** Swift (TelegramCore), SwiftSignalKit, XCTest (`Tests/StateSync`), Bazel through `Make.py`.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, section 3 and the Constraints. The code
moved on since the spec was written (stage 7, the differenceTooLong work, the follow-ups, stage 3); each page encodes
the CURRENT behaviour, and `research-notes.md` ("Spec deviations") lists where the pages deviate from the spec's text.

**Appendix:** `docs/superpowers/plans/2026-10-16-state-sync-stage4/`
- `task-<ID>.md`: each task's design, today's code, the edits, the tests with full code, the equivalence checks and the
  commit message. Line numbers in "Today" sections are `c8f03248d4`'s; in `AccountStateManager.swift` they shift by
  +1 after line 979 on the plan base. Every anchor is text, not a line number;
- `tasks-{Q,E,D,N}.json`: the exact edits, applied by `apply_task.py`;
- `move_E1.py`, `move_E2.py`, `move_Q2.py`, `move_N1.py`, `move_N2.py` (with `n_impl_switch.py`, their shared reader):
  deterministic, self-checking move scripts. Each checks that the moved lines are identical as a multiset, that every
  unit is present once and in order, and writes nothing on failure. Each refuses a second run;
- `research-notes.md`: the drafting checker's composition, interface table, equivalence read and risks.

Branch: `refactor/state-sync`. Plan base: the commit that adds this plan.

**Composition on the plan base (controller, 2026-10-16).** A fresh `git archive` of `8d988ffb25` (code identical to
`162509cba2`) took every task in order, Q1 → N3: every `--check`, `--dry-run` and real run succeeded, with the scripts'
own reports as in research-notes (Q2: 132 renames in 18 files; N2: 8 runners, 244 body lines), and the static test
counts are those of the table below. The N3 snapshot typechecks against the build's prebuilt modules (exit 0).

## Global Constraints (spec "Constraints" and the owner rules)

- **Behaviour-preserving:** no sync behaviour change. The harness suite is the equivalence check. A behaviour change
  found mid-stage is reported, not made.
- **Nothing in the state update path gives up,** except in a logout-type situation. The notification extension never
  resets the account.
- **TelegramCore is shared with Telegram-Mac:**
  - no UIKit or Display;
  - no new availability-gated API;
  - public API changes in place only. AccountStateManager's public declarations must stay identical, and every new
    type here is internal;
  - persisted encodings (PostboxCoding, `AuthorizedAccountState`, `ChannelState`) stay byte-identical.
- **Builds use `-warnings-as-errors`.**
- **`Queue.async` and `deliverOn` run inline on the target queue** (`SwiftSignalKit/Source/Queue.swift`): no step may
  add a real dispatch where an inline call happens today, or remove one. An always-on-queue `queue.async` may become a
  direct call only with `assert(queue.isCurrent())` and a caller list (N3).
- **Dictionary iteration order that feeds branch-merge order is preserved:** keep the container types.
- **Avoid the Swift 6.4 miscompile shape:** a local `let` closure with a `[weak x]` capture list that also captures a
  mutable local and never escapes.
- **No new `import Postbox` / `.postbox` access outside the allow-lists** (TelegramCore itself is exempt from the
  import check, so neither list changes).

## Rulings (controller, 2026-10-16)

1. **N3 is added** after N2: spec 3.2 asks for the always-on-queue helper conversion with an assert; the drafts left it
   out (research-notes "Remaining" 1). `task-N3.md` re-checks the nine callers on the composed tree.
2. **The two teardown-only lifetime changes are accepted:** E1 (the two fan-out disposables are disposed in the hub's
   `deinit`, after the Impl's `deinit` body) and E2 (the reset's first transaction retains the coordinator, not the
   Impl). The reviewers confirm that neither is observable outside teardown.
3. **`addPollCompletion` / `removePollCompletion` keep their names:** they serve the public `pollStateUpdateCompletion`.
4. **Prose mentions of old names** in test doc comments, and the log strings, are left for stage 6's docs pass (log
   strings stay byte-identical by design).
5. **The Q4 delivery order is preserved** (behaviour-preserving stage; ruled 2026-10-16 and pinned by `e28b87763f`).
6. **N2's `private typealias SignalKitTimer` in two files** (`+BatchUpdates`, `+GapWait`) is accepted: a one-line
   alias, not a logic block.
7. **No compile-RED Bazel cycle** after `--tests` for tasks whose new tests name types the task introduces (Q1, E1,
   E2, Q2): that they fail to compile is certain and costs a full cycle. **D1's run after `--tests` stays:** its two
   new tests are characterization tests that must pass on the code before D1.
8. **Execution runs in groups** (G-Q1: Q1; G-E: E1, E2; G-D: D1, D2; G-QN: Q2, N1, N2, N3): one implementer per group,
   one commit per task, the suite green at the page's count after each task; an equivalence review after each group.

## Review Focus

These are the paths the harness does not pin; the reviewers check them by reading (research-notes, "Equivalence risks
per task"):
- **Q1:** value semantics (one get, mutate, set per call); every moved loop beside its old text; the merged barrier's
  id is drawn after the new poll's, and only when there is something to merge; the mismatch asserts trap under XCTest,
  so no test exercises a mismatch.
- **E1:** the three-phase order of `dispatch` against the old `processEvents` arm; the nine `fileprivate` pipe
  forwarders stay in `AccountStateManager.swift`; the deinit order of the two fan-out disposables.
- **E2:** the lazy coordinator has no side effect on creation; both `cycleEnded` calls come after
  `currentChannelOperationsContext = nil` (D2's equivalence depends on that order).
- **D1:** the two arms against the old app and extension pollers, and `applyDifferenceAnswer` against both old answer
  handlers; the one place where two textual hops became one shared line (one hop per path, as before); the extension
  still re-reads `pts_total_limit` per try, the app once; `take(1)` on the extension's `stateView`.
- **D2:** the no-results path is re-entrant one level deep (`finishPollCycle` → … → `finishPollCycle`, with the context
  already nil); the `nil`-events arm is preserved; no harness test covers the empty-context end.
- **Q2:** the gap wait's duration is read when the timer starts (the Impl's `let`), not when the operation is queued;
  a timeout of 0 no longer takes the batch branch (unreachable); a batch/gap cross-pop now asserts (unreachable);
  strings untouched (read the rename diff with `--word-diff`).
- **N1:** widening only; nothing outside the state manager starts reading a widened member.
- **N2:** each moved body against its old case body; the dispatch lines match their labels (same bindings, same order).
- **N3:** every caller on the queue, in the context `task-N3.md` gives; no caller added since.

## How every task runs

All commands run from the worktree root.
- **Exact edits:** `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . <ID> --check|--tests|--prod`.
- **Move scripts:** `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_<ID>.py . [--dry-run]`. Always
  `--dry-run` first.
- **Tests:** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Judge a run by the
  **last** `Executed N tests, with 0 failures` line of
  `bazel-out/*/testlogs/submodules/TelegramCore/TelegramCoreTests/test.log` plus exit 0; per-suite lines also say
  "with 0 failures" and do not count.

Every task follows the same procedure:
1. Read the page in full.
2. Run the move script, if any: `--dry-run`, then the real run.
3. Apply the JSON edits: `--check`, `--tests`, `--prod` (D1: run the suite after `--tests`, as its page says).
4. Run the page's equivalence checks.
5. Run the tests: `Executed N tests, with 0 failures` at the count below, exit 0.
6. Commit with the page's message (new files `git add`ed; nothing else staged).

A refactor has no RED: the suite stays green, at the same count except where a task adds unit tests.

Nothing was built with Bazel before execution: fix compile errors minimally, in the spirit of the page, and report each
one. Never edit a test to make it pass. A harness test failing after a refactor means behaviour changed: stop and
report.

## Tasks

`TC` is the TelegramCoreTests count after each task. The base is 510.

| # | ID | Title (page) | Group | TC |
|---|---|---|---|---|
| 1 | Q1 | `StateOperationQueue`: the operations array and its placement rules leave `AccountStateManager.Impl` | G-Q1 | 522 |
| 2 | E1 | `AccountStateEventHub`: the event pipes, subscriber contexts and the `processEvents` fan-out (`move_E1.py`) | G-E | 524 |
| 3 | E2 | `ChannelResetCoordinator`: the asynchronous channel resets (`move_E2.py`) | G-E | 526 |
| 4 | D1 | `DifferencePolicy` and `fetchAndApplyDifference(policy:)`: one getDifference attempt for the app and the extension | G-D | 528 |
| 5 | D2 | `finishPollCycle` is the only place isUpdating goes false | G-D | 528 |
| 6 | Q2 | The operation kinds take the spec's names; `gapWait` has no payload; `gapWaitTimeout` is an init parameter (`move_Q2.py`) | G-QN | 529 |
| 7 | N1 | `AccountStateManager.Impl`, and what its runners read, become internal (`move_N1.py`) | G-QN | 529 |
| 8 | N2 | One runner per operation kind in `AccountStateManager+<Kind>.swift` (`move_N2.py`) | G-QN | 529 |
| 9 | N3 | `addOperation` is a direct call with `assert(queue.isCurrent())` | G-QN | 529 |

- [ ] **Q1** — procedure, ID `Q1`.
- [ ] **E1** — procedure, ID `E1`. Run `move_E1.py` first.
- [ ] **E2** — procedure, ID `E2`. Run `move_E2.py` first.
- [ ] **D1** — procedure, ID `D1`. Run the suite after `--tests`: 528, 0 failures, the two new tests passing on the
  code before D1; then `--prod` and the suite again at 528.
- [ ] **D2** — procedure, ID `D2` (no test part).
- [ ] **Q2** — procedure, ID `Q2`. Run `move_Q2.py` first; its JSON anchors are post-rename text.
- [ ] **N1** — procedure, ID `N1`. `move_N1.py` is the whole task (the JSON entry is empty).
- [ ] **N2** — procedure, ID `N2`. `move_N2.py` is the whole task; `git add` the 8 new files.
- [ ] **N3** — procedure, ID `N3` (no test part).
- [ ] **Stage end:**
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build` → exit 0;
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-postbox.sh` → 209;
  - the full suite 20 times in a row
    (`bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-loop.sh 1 20 <outdir>`, which judges each run by
    its final total), every run `Executed 529 tests, with 0 failures`;
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/public-diff.sh <plan base> HEAD <outdir>` →
    identical, except a doc-comment "open" false positive, each one named;
  - the 19 new unit tests are mutation-checked: each is seen failing under a scratch break of the rule it pins (break,
    run, record the failing tests, revert; `git status` clean afterwards);
  - TelegramCore's SwiftPM `swift build` is recorded as-is (it fails at baseline: it expects Telegram-Mac's checkout
    layout);
  - the final review on the most capable model, one fix dispatch carrying every ruled finding, a scoped re-review;
    leftover wording goes to `followups.md` ("Parked from stage 4").
