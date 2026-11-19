# State Sync Stage 5 (Replay Phases) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 5 of the behaviour-preserving state-sync refactor, spec section 4. `replayFinalState`
(`Sources/State/Sync/StateReplay.swift`, 2,300 lines in one function at the base) becomes phases:
- `verify` names its three checks (`ReplayRejection`);
- `prepare` holds what the replay does before its first operation (`ReplayPrepass`);
- a `ReplayContext` holds the function's locals, and its methods are the loop, the tail and the result;
- one method per replayed operation, in `StateReplay+<Family>.swift`;
- the operations are split up front into content and a typed `StateAdvance`, applied after all content;
- `finalize`'s 24 steps are named methods;
- a `StoreMessage(updating:attributes:tags:)` helper replaces the rebuilds whose fields are identical.

**Architecture** (all new types and members internal; research-notes section 7 is the full interface table):
- **V1:** `enum ReplayRejection` (`missingPeers`, `accountStateChanged`, `channelStateChanged`) with `verify` and its
  named predicates, in `Sources/State/Sync/StateReplayVerification.swift`. `replayFinalState` maps a rejection to nil
  and logs exactly as today.
- **P1:** `struct ReplayPrepass` and `static func prepare(transaction:finalState:)` in
  `Sources/State/Sync/StateReplayPrepass.swift` (`move_P1.py`); 14 prologue statements move into it in order.
- **C1:** `final class ReplayContext` in `StateReplay.swift` (`move_C1.py`): 61 stored properties (9 inputs, 7 from
  the prepass, 45 accumulators), the nested types, `addMessageThreadStatsDifference`, `applyContentOperations`,
  `finalize()` and `buildResult()`. `replayFinalState` builds the context, runs it and returns its result. The only
  rewritten moved lines are design ruling 4's three.
- **M1:** 84 `apply<Case>` methods in 12 `StateReplay+<Family>.swift` files (`move_M1.py`); the switch is a dispatcher
  with all 86 labels, two of which (`UpdateAttachMenuBots`, `UpdateWalletTonConnectEvent`) keep their `break` bodies.
- **B1:** `struct StateAdvance`, `struct BatchedReplayOperations` and `batchContentAndDeferStateOperations` in
  `Sources/State/Sync/StateReplayBatching.swift` replace `optimizedOperations`; `applyStateAdvance` heads
  `StateReplay+StateAdvance.swift`.
- **F1:** `finalize()` calls 24 step methods in `StateReplay+Finalize.swift` (`move_F1.py`); the two fire-and-forget
  account-manager steps are labelled in place.
- **S1:** `StoreMessage(updating:attributes:tags:)` in `Sources/State/Sync/StoreMessage+Updating.swift`, used at the
  seven identical-field sites; the one differing site (`UpdateExtendedMedia`) keeps its rebuild and gains a comment.

**Tech Stack:** Swift (TelegramCore), Postbox, XCTest (`Tests/StateSync`), Bazel through `Make.py`.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, section 4 and the Constraints.
**Binding design:** `docs/superpowers/plans/2026-10-16-state-sync-stage5/design.md` (the architect's, 2026-10-16).
It fixes every name, file, order, doc comment and anchor; its section 9 lists where the code forces a deviation from
the spec's text.

**Appendix:** `docs/superpowers/plans/2026-10-16-state-sync-stage5/`
- `design.md`: the binding design;
- `task-<ID>.md`: each task's design, today's code, the edits, the tests with full code, the equivalence checks and
  the commit message. Line numbers are `061f30d1d8`'s; every anchor is text, not a line number;
- `tasks-{VB,C,M,FS}.json`: the exact edits, applied by `apply_task.py`;
- `move_P1.py`, `move_C1.py`, `move_M1.py`, `move_F1.py`: deterministic, self-checking move scripts. Each verifies
  what it moves, prints a `verified:` line, writes nothing on failure, and refuses a second run;
- `research-notes.md`: the drafting checker's composition, compile results, interface table, equivalence read,
  harness coverage and risks.

Branch: `refactor/state-sync`. Plan base: the commit that adds this plan.

**Composition on the plan base (drafting checker, 2026-10-16; research-notes sections 4-10).** A fresh
`git archive 061f30d1d8` (code identical to `91d771782b`, the plan base's code) took every task in order, V1 → S1, with
no collision. Every move script's dry run and real run succeeded with the design's `verified:` line, and every script
and JSON entry refused a second run. All 32 module typechecks (8 trees × Sources with `-warnings-as-errors`, `--sil`,
`--emit`, `--tests`) exit 0 with only the base's three test warnings; a release-shaped `-Osize` SIL pass exits 0 on
the base and the final tree. The swift-api-digester dump is identical to the base's after every task, and the
`public`/`open` line multiset is unchanged (11,651). The static test counts are those of the table below. **Nothing
was built or run with Bazel.**

## Global Constraints (spec "Constraints" and the owner rules)

- **Behaviour-preserving:** no sync behaviour change. The harness suite is the equivalence check. A behaviour change
  found mid-stage is reported, not made.
- **Nothing in the state update path gives up,** except in a logout-type situation. The notification extension never
  resets the account.
- **TelegramCore is shared with Telegram-Mac:**
  - no UIKit or Display;
  - no new availability-gated API;
  - public API changes in place only; every new type here is internal, and `replayFinalState`'s signature is
    unchanged;
  - persisted encodings (PostboxCoding, `AuthorizedAccountState`, `ChannelState`) stay byte-identical.
- **Builds use `-warnings-as-errors`.**
- **No dispatch, signal, queue hop, `Queue.async` or `deliverOn` is added or removed.** The replay stays one
  synchronous call inside the caller's transaction (design ruling 9).
- **No log string changes** (design ruling 7): the 12 `Logger.shared.log(` lines of the replay stay byte-identical.
- **Container types are kept** (dictionary iteration order matters): every accumulator keeps its base declaration.
- **Avoid the Swift 6.4 miscompile shape:** a local `let` closure with a `[weak x]` capture list that also captures a
  mutable local and never escapes.
- **No new `import Postbox` / `.postbox` access outside the allow-lists** (TelegramCore itself is exempt from the
  import check, so neither list changes).

## Rulings (controller, 2026-10-16)

1. **Design section 0's ten rulings are binding** (`ReplayContext` a `final class`; the order V1 → S1; prepass values
   keep their names; exactly three rewrites of moved lines outside S1; all 86 labels kept, the four state labels
   commented as never reached; the two `break`-only cases stay in the dispatcher; `ReplayRejection`'s precedence; the
   entry point's signature; no dispatch added or removed; four `private` helpers become internal).
2. **Design section 10's open questions take the recommended answers:** `ReplayRejection` does not travel up through
   `applyReplay`; the "failed to verify final state" line does not name the rejection; the test doc comments naming
   `verifyTransaction` (`PinnedForumTopicsPeerTests.swift:16`, `:51`) are left for stage 6; `walletStoreMessage` does
   not use the S1 helper (followups); `applyUpdatedThemes` is not split.
3. **M1's six family-doc wraps are approved** (research-notes 3.1). `+Messages`' doc is three `///` lines (244
   characters cannot fit two lines of 120 columns), and the `+ReadStates`, `+Threads`, `+Settings`, `+SecretChats` and
   `+Payments` docs are two each. They are wrapped greedily at 120 columns with the words of design section 3, the
   rule that reproduces design 1.5's two `+StateAdvance` lines. Comment-only; `design.md` stays as the architect
   wrote it.
4. **F1's doc-wrap reading stands** (research-notes 3.2): the same 10 step docs wrap under either reading.
5. **No compile-RED Bazel cycle for any task.** Every task with tests (V1, P1, B1, S1) names its own new API in them,
   so their failing to compile after `--tests` is certain and costs a full cycle. The suite runs once per task, after
   the whole task is applied.
6. **New tests are not harness tests.** A *harness* test failing after a task means behaviour changed: stop and
   report. One of the stage's 16 *new* unit tests failing while the production tree reproduces IDENTICAL from the
   scripts is a test-authoring defect (none of them has ever run): the implementer reports the assertion output and
   the controller rules. The test is fixed only after that ruling, and the page is updated in the same commit.
7. **Execution runs in groups:** G-V (V1), G-PC (P1, C1), G-M (M1), G-B (B1), G-FS (F1, S1). One implementer per
   group, one commit per task, the suite green at the page's count after each task; every commit reproduced from the
   scripts; an equivalence review after each group.
8. **`apply_task.py` is stage 4's**, with its docstring's stage number corrected.

## Review Focus

These are the paths the harness does not pin; the reviewers check them by reading (design section 8; research-notes
sections 9, 11 and 12):
- **V1:** with both checks failing, the account state is reported and every channel is still checked and logged; the
  caller tests `!= nil`, so its log line and its nil are unchanged. `channelStateMatches` against base `:93-99` and
  `accountStateMatches` against `:77-81`: same operand order. Harness-dark: `verify` through a state manager for a
  missing peer, a changed channel pts, and both failing at once.
- **P1:** the 14 statements read only their own names, `transaction` and `finalState`; the values reach the context by
  copy (copy-on-write until the first write); `var` stays for the two the replay goes on writing. Harness-dark: the
  pre-cached story writes, the read maxima as `.AddMessages` uses them, the conference invitations, the wallet
  transfer mapping.
- **C1:**
  - the three rewrites: value captures against today's by-reference captures of `langPackDifferences` and
    `updatedThemes` (no write after the closures form), and `self.` in `.DeleteMessages`' synchronous callback, which
    re-enters `addMessageThreadStatsDifference`;
  - stored-property initialisation order against the prepass (all pure); `peerActivityTimestamps` and
    `addedIncomingMessageIds` continuing from the prepass values;
  - **exclusivity is now checked at run time** for class stored properties where the base's locals were checked
    statically (research-notes 9.6 is an argument, not a measurement). Name and read the two `inout` member sites
    (`recordPeerActivityTimestamp(… into: &peerActivityTimestamps)`, `recordUpdatedWebpage(… into:
    &updatedWebpages)`) and the `.DeleteMessages` callback's re-entry: a trap there fires only on paths the harness
    does not reach;
  - the context's lifetime ends when `replayFinalState` returns. Harness-dark: both capture-list rewrites.
- **M1:** each moved body against its old case body; the 84 parameter types against the enum; the two `@escaping`
  parameters (harmless; not needed by the bodies); `var messages = messages` in `applyAddMessages`. Harness-dark:
  design section 6's 68 content cases (84 methods, 16 reached), among them all calls and payments cases.
- **B1:** `content` against `optimizedOperations`' output minus its state tail; `applyStateAdvance` against `:189-203`
  plus the four case bodies; the state operations no longer pass through `walletTonConnectEvents` (safe by its
  `default: return []`); the batcher now runs after `ReplayContext.init` (pure; no transaction call between).
- **F1:** step boundaries; step 12 still starts with the `fetchGlobalPrivacySettings` read; the two step-level locals
  stay in their steps; the fire-and-forget comment and doc move nothing. Harness-dark: steps 2, 5-10, 14-21, 23, 24.
- **S1:** each site's fields against the helper's (T4 and T6 pass `tags`, the rest `currentMessage.tags`); the deleted
  forward-info locals were pure reads; T8 keeps its full rebuild; `flatMap(StoreMessageForwardInfo.init)` resolves to
  `init(_:)` as at the old sites. Harness-dark: all eight sites (the unit test pins the helper).

## How every task runs

All commands run from the worktree root; `P=docs/superpowers/plans/2026-10-16-state-sync-stage5`.
- **Exact edits:** `python3 $P/apply_task.py . <ID> --check|--tests|--prod`.
- **Move scripts:** `python3 $P/move_<ID>.py . [--dry-run]`. Always `--dry-run` first.
- **Tests:** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Judge a run by the
  **last** `Executed N tests, with 0 failures` line of
  `bazel-out/*/testlogs/submodules/TelegramCore/TelegramCoreTests/test.log` plus exit 0; per-suite lines also say
  "with 0 failures" and do not count.

Every task follows the same procedure:
1. Read the page in full.
2. Run the move script, if any: `--dry-run`, then the real run. It must print the page's `verified:` line.
3. Apply the JSON edits: `--check`, then `--tests` (if the task has tests), then `--prod`. **P1 and M1 compile only
   after both halves** (the move script and the JSON); C1's and F1's JSON entries are empty (`--check` only).
4. Run the page's equivalence checks.
5. Run the tests once: `Executed N tests, with 0 failures` at the count below, exit 0.
6. Commit with the page's message (new files `git add`ed; nothing else staged).

A refactor has no RED: the suite stays green, at the same count except where a task adds unit tests.

Nothing was built with Bazel before execution: fix compile errors minimally, in the spirit of the page, and report each
one. Never edit a harness test to make it pass; a new test is handled by ruling 6.

## Tasks

`TC` is the TelegramCoreTests count after each task. The base is 530.

| # | ID | Title (page) | Group | TC |
|---|---|---|---|---|
| 1 | V1 | `ReplayRejection` names the three verification checks | G-V | 536 |
| 2 | P1 | `ReplayPrepass.prepare` holds what the replay does before its first operation (`move_P1.py`) | G-PC | 539 |
| 3 | C1 | `ReplayContext` holds `replayFinalState`'s locals; the loop, the tail and the result become its methods (`move_C1.py`) | G-PC | 539 |
| 4 | M1 | One method per replayed operation, in `StateReplay+<Family>.swift` (`move_M1.py`) | G-M | 539 |
| 5 | B1 | `batchContentAndDeferStateOperations` and `StateAdvance` replace `optimizedOperations` | G-B | 545 |
| 6 | F1 | `finalize`'s 24 steps become named methods in `StateReplay+Finalize.swift` (`move_F1.py`) | G-FS | 545 |
| 7 | S1 | `StoreMessage(updating:attributes:tags:)` replaces the replay's identical-field rebuilds | G-FS | 546 |

- [ ] **V1** — procedure, ID `V1`; `git add` the 2 new files.
- [ ] **P1** — procedure, ID `P1`. Run `move_P1.py` first, then the JSON (`--tests`, `--prod`); `git add` the 2 new
  files.
- [ ] **C1** — procedure, ID `C1`. `move_C1.py` is the whole task (the JSON entry is empty).
- [ ] **M1** — procedure, ID `M1`. Run `move_M1.py` first, then the JSON (`--prod`; no tests); `git add` the 12 new
  files.
- [ ] **B1** — procedure, ID `B1`; `git add` the 2 new files.
- [ ] **F1** — procedure, ID `F1`. `move_F1.py` is the whole task (the JSON entry is empty); `git add` the new file.
- [ ] **S1** — procedure, ID `S1`; `git add` the 2 new files.
- [ ] **Stage end:**
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh build` → exit 0;
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-postbox.sh` → 209;
  - the full suite 20 times in a row
    (`bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-loop.sh 1 20 <outdir>`, which judges each run by
    its final total), every run `Executed 546 tests, with 0 failures`;
  - `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/public-diff.sh <plan base> HEAD <outdir>` →
    identical, except a doc-comment "open" false positive, each one named;
  - the 16 new unit tests are mutation-checked: each is seen failing under a scratch break of the rule it pins (break,
    run, record the failing tests, revert; `git status` clean afterwards);
  - TelegramCore's SwiftPM `swift build` is recorded as-is (it fails at baseline: it expects Telegram-Mac's checkout
    layout);
  - the final review on the most capable model, one fix dispatch carrying every ruled finding, a scoped re-review;
    leftovers go to `followups.md` ("Parked from stage 5"), among them: release compilation exercised only up to the
    SIL optimizer before execution (the stage-end app build is a debug build); the `.UpdateAttachMenuBots` comment
    line over 120 columns (as at the base); `walletStoreMessage` and the S1 helper; the `verifyTransaction` mentions
    in `PinnedForumTopicsPeerTests`.
