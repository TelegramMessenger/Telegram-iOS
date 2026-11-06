# State Sync Stage 3 (Typed Seams) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 3 of the behaviour-preserving state-sync refactor:
- the typed seams of spec section 2;
- the `UpdateInterpreter` struct conversion;
- the refactor-shaped follow-ups that belong here.

**Architecture:**
- **Seams 1-2 (S1, S2):** `SequenceSpan` replaces the common-box skip/apply/gap checks, and `ChannelRecoveryRequests`
  replaces `channelsToPoll` and `missingUpdatesFromChannels`.
- **S3:** the post-switch tail moves into `Sync/SyncChannelRecovery.swift`.
- **Seam 3 (O1, O2):** `DifferenceOutcome` replaces pollDifference's tuple, in the app and in the extension.
- **Seam 4 (O3):** `AccountFinalState.followUp` drives `processUpdateGroups`.
- **Seam 5 (R1, R2):** `ReplayPolicy` and one `FinalStateReplayer.applyReplay` replace the six replay sites.
- **Seam 6 (R3):** `ChannelPollOutcome` replaces pollChannel's tuple.
- **R4, R5:** R2's leftover parameters go, and `HoleFromPreviousState` is reshaped.
- **The interpreter (I1, I2):** its locals become `struct UpdateInterpreter`, and every case body moves verbatim into
  family files, by self-checking scripts.
- **Seam 7 (I3):** `AccountFinalStateEvents`' memberwise init loses its defaults.

**Tech Stack:** Swift (TelegramCore), SwiftSignalKit, XCTest (`Tests/StateSync`), Bazel through `Make.py`.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, section 2 and the Constraints. The code has
moved on since the spec was written: stage 7, the differenceTooLong work and the follow-ups. Each seam encodes the
CURRENT behaviour, and every page records where it deviates from the spec's text.

**Appendix:** `docs/superpowers/plans/2026-10-16-state-sync-stage3/`
- `task-<ID>.md`: each task's design, the declarations, the site mapping, the equivalence checks, tests and commit
  message;
- `tasks-{S,O,R,I}.json`: the exact edits;
- `move_S3.py`, `move_I1.py`, `move_I2.py`, `move_I3.py`: deterministic, self-checking move scripts. Each run checks
  that the moved lines are identical as a multiset, that every case is present once, and that order is preserved;
- `apply_task.py`;
- `research-notes.md`: per-area notes, spec deviations, interfaces, counts, equivalence risks.

Branch: `refactor/state-sync`. Plan base: the commit that adds this plan.

## Global Constraints (spec "Constraints" and the owner rules)

- **Behaviour-preserving:** no sync behaviour change. The harness suite is the equivalence check.
- **Nothing in the state update path gives up,** except in a logout-type situation.
- **TelegramCore is shared with Telegram-Mac:**
  - no UIKit or Display;
  - no new availability-gated API;
  - public API changes in place only. AccountStateManager's public declarations must stay identical, and every new
    type here is internal;
  - persisted encodings stay byte-identical.
- **Builds use `-warnings-as-errors`.**
- **`Queue.async` and `deliverOn` run inline on the target queue:** no step may add a real dispatch where an inline
  call happens today, or remove one.
- **Dictionary iteration order that feeds branch-merge order is preserved:** keep the container types.
- **Avoid the Swift 6.4 miscompile shape:** a local `let` closure with a `[weak x]` capture list that also captures a
  mutable local and never escapes.

## Rulings (controller, 2026-10-16)

- **S1:** `SequenceSpan.classify(local:afterHole:)` never evaluates `end - count` after a hole, exactly as today's
  short-circuit does, so the trap behaviour on malformed server spans is unchanged.
- **R2:** two log-only changes are accepted:
  - the async channel reset gains the slow-replay log line;
  - the timed window excludes the deleted-ids bookkeeping.
- **Stale test doc comments** that name identifiers removed by S2 and S3 are refreshed in stage 6's docs pass.

## Review Focus

These are the paths the harness does not pin; the reviewers check them by reading:
- **`DifferenceOutcome`:** `.stateChangedMeanwhile` and `.replayRejected`, which share the restart arm (audit Q6).
- **`followUp`:** the pushed `.discard` path (G5), and a `CHANNEL_PRIVATE` channel poll's `.applyThenPoll`.
- **`pollChannel`'s outcomes:** `CHANNEL_PRIVATE`/`INVALID` and no input channel.
- **The extension:** its AUTH_KEY_DUPLICATED, mismatch, rejected and no-inner-state outcomes.
- **Previous-state holes:** added end to end on a reset or a `channelDifferenceTooLong`. R5 changes their container.
- **I2's moved case bodies:** the move script's proof covers them, but each family file must compile in the module
  without new captures or a changed evaluation order.

## How every task runs

All commands run from the worktree root.
- **Exact edits:** `python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . <ID> --check|--tests|--prod`.
- **Move scripts:** `python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/move_<ID>.py .`. Run with `--dry-run`
  first where the page says so.
- **Tests:** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`.

Every task follows the same procedure:
1. Read the page in full.
2. Run the move script, if any, as the page says.
3. Apply the JSON edits: `--check`, `--tests`, `--prod`.
4. Run the tests: `Executed N tests, with 0 failures` at the count below, exit 0.
5. Commit with the page's message.

A refactor has no RED: the suite stays green, at the same count except where a task adds unit tests.

Nothing was compiled before execution: fix compile errors minimally, in the spirit of the page, and report each one.
Never edit a test to make it pass. A test failing after a refactor means behaviour changed: stop and report.

## Tasks

`TC` is the TelegramCoreTests count after each task. The base is 493.

| # | ID | Title (page) | TC |
|---|---|---|---|
| 1 | S1 | `SequenceSpan`: one skip rule for the common box's pts, qts and seq | 498 |
| 2 | S2 | `ChannelRecoveryRequests` replaces `channelsToPoll` and `missingUpdatesFromChannels` | 502 |
| 3 | S3 | Extract the channel recovery tail into `Sync/SyncChannelRecovery.swift` (`move_S3.py`) | 502 |
| 4 | O1 | `DifferenceOutcome`: what a getDifference attempt came to, handled by one exhaustive switch | 502 |
| 5 | O2 | `standalonePollDifference` produces `DifferenceOutcome`; its unused tuple elements go | 502 |
| 6 | O3 | `AccountFinalState.followUp` drives `processUpdateGroups`' completion | 503 |
| 7 | R1 | `ReplayPolicy` replaces replayFinalState's `skipVerification` and `ignoreDate` | 503 |
| 8 | R2 | One `FinalStateReplayer.applyReplay` for the six replay sites | 505 |
| 9 | R3 | `ChannelPollOutcome` replaces pollChannel's tuple | 505 |
| 10 | R4 | `AccountMutableState`'s branch initializer drops the three always-empty lists | 505 |
| 11 | R5 | `namespacesWithHolesFromPreviousState` becomes `[PeerId: Set<MessageId.Namespace>]`; `HoleFromPreviousState` goes | 506 |
| 12 | I1 | The interpreter's locals become `struct UpdateInterpreter` (`move_I1.py`) | 506 |
| 13 | I2 | Every case of `UpdateInterpreter.apply(_:)` becomes a method in a family file (`move_I2.py`) | 506 |
| 14 | I3 | Seam 7: `AccountFinalStateEvents`' memberwise init has no default values (`move_I3.py`) | 506 |

- [ ] **S1** — procedure, ID `S1`.
- [ ] **S2** — procedure, ID `S2`.
- [ ] **S3** — procedure, ID `S3`. Run `move_S3.py` first.
- [ ] **O1** — procedure, ID `O1`.
- [ ] **O2** — procedure, ID `O2`.
- [ ] **O3** — procedure, ID `O3`.
- [ ] **R1** — procedure, ID `R1`.
- [ ] **R2** — procedure, ID `R2`.
- [ ] **R3** — procedure, ID `R3`.
- [ ] **R4** — procedure, ID `R4`.
- [ ] **R5** — procedure, ID `R5`.
- [ ] **I1** — procedure, ID `I1`. Run `move_I1.py` first.
- [ ] **I2** — procedure, ID `I2`. Run `move_I2.py` first.
- [ ] **I3** — procedure, ID `I3`. Run `move_I3.py` first.
- [ ] **Stage end:**
  - `run-make.sh build` → exit 0;
  - `PostboxTests` → 209;
  - the full suite 20 times in a row
    (`bash /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/run-loop.sh <n> <n+19>`,
    which judges each run by its final total), every run `Executed 506 tests, with 0 failures`;
  - a public-declaration diff of TelegramCore Sources against the plan base, which must show none;
  - TelegramCore's SwiftPM `swift build` is recorded as-is. It failed at baseline here because it expects
    Telegram-Mac's checkout layout.
