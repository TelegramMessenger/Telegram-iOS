# State Sync Fixes Implementation Plan (stage 7, ahead of stages 3-6)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix 16 verified state-sync defects (G1, C2, C3, Q3, Q4, Q1, Q2, Q11, G2, R1, R2, R6, C11, G4, Q13 including its notification-extension variant, Q12), each test-first, one commit per fix.

**Architecture:** Every defect is already pinned by a characterization test in `submodules/TelegramCore/Tests/StateSync` or gets a new test. Each task first changes the pinning assertion to the correct behaviour (or adds the test) and sees it fail, then applies the minimal production change and sees it pass. All exact text replacements and new test files come from `stage7_fixes.json` through `apply_fix.py`; test code that goes into an existing file is inserted by hand from the fix's page.

**Tech Stack:** Swift 6.4 compiler in Swift 5 mode, SwiftSignalKit, Postbox, TelegramApi, XCTest (`ios_unit_test`), Bazel via `Make.py`, Python 3 stdlib.

**Spec:** `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md` (stage 7, moved ahead of stages 3-6 by the owner on 2026-10-15). Issue ids: `docs/state-sync-audit-2026-10.md` section 9; Q13: `docs/superpowers/reports/2026-10-15-state-sync-q13-poll-result-loss.md`.

**Appendix:** `docs/superpowers/plans/2026-10-15-state-sync-fixes/`:
- `fix-<ID>.md`: one page per fix (today's behaviour, design, behaviour change, RED expectation, risks, every edit, the test code to insert by hand, the commit message). Read it before the task.
- `stage7_fixes.json` + `apply_fix.py`: the exact replacements and new test files. `python3 apply_fix.py . <ID> --check | --tests | --prod`.
- `research-notes.md`: per group, the order rationale, cross-group interactions and what the research verified.

Verified while planning: applying all 17 fixes in this plan's order to a copy of HEAD 209e3654c1, every exact replacement matched exactly once at its turn. Each research group type-checked its production and test changes against the worktree's prebuilt modules with `-warnings-as-errors`; the `nse` and `events` groups also linked and ran their tests by hand (RED and GREEN observed). The other groups' RED/GREEN are traced from the code, not observed.

## Global Constraints

- Work only in the worktree `/Users/isaac/build/telegram/telegram-ios/.claude/worktrees/state-sync`, branch `refactor/state-sync`. Never push, never merge.
- Fix exactly the defect a task names; no refactoring (stages 3-6 restructure later). TelegramCore is shared with Telegram-Mac: no public API change, no UIKit/Display, no availability-gated API. `-warnings-as-errors`.
- `Queue.async`/`deliverOn` keep their inline semantics; the Q13 fixes replace two specific trailing `deliverOn`s by explicit hops, which IS those fixes.
- Avoid the Swift 6.4 miscompile shape (a local `let` closure with a `[weak x]` capture list that also captures a `var` and never escapes).
- Persisted encodings unchanged.
- Test-first: the RED run must show the task's flipped or new tests failing for the reason its page states, and nothing else failing. A task whose RED would trap the process (Q3, G4) skips the RED run.
- Build/test: `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (TelegramCoreTests; 344 tests at the start) and `... run-make.sh build`. If a build fails with ENOSPC, wait and retry once; never delete caches.
- Each commit message is the one on the fix's page, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- If a replacement fails (`apply_fix.py` prints FAIL and writes nothing), do not hand-edit around it: stop and report.

## Review Focus

1. **A fix that changes another flow's pinned behaviour**: every task runs the whole TelegramCoreTests target, so an unrelated characterization test that starts failing is a finding; it must be explained (the page lists known interactions) before its assertion changes, and only by the task that caused it.
2. **Event delivery order after Q4/Q1/Q12**: these deliver events that were dropped or stalled before; their tests pin which events arrive and when (Tasks 2, 5, 6).
3. **Traffic G1 adds to the channel-reset paths** (C1, Q9, C5, C6 remain open): G1's tests pin the request sequence for an unknown-state channel on both the push and the difference path (Task 16).
4. **The notification extension's result on tooLong and on a raced replay**: Q3 pins "done, nothing written"; Q13-extension pins the operator shape (Tasks 7, 8).
5. **Flakiness**: the final task runs every StateSync class 20 times; after Q13 no stall is expected at all.

## Task procedure (the same for every fix task)

For fix `<ID>` with expected count `N`:

- [ ] **Step 1: Read** `docs/superpowers/plans/2026-10-15-state-sync-fixes/fix-<ID>.md` in full.
- [ ] **Step 2: Check** `python3 docs/superpowers/plans/2026-10-15-state-sync-fixes/apply_fix.py . <ID> --check` → `<ID>: k replacements apply cleanly`.
- [ ] **Step 3: Tests first** `python3 docs/superpowers/plans/2026-10-15-state-sync-fixes/apply_fix.py . <ID> --tests`, then insert by hand every block the command lists under "INSERT BY HAND", exactly where its placement says, with the code from the page's "Test code to INSERT BY HAND" section.
- [ ] **Step 4: RED** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Expected: the failures the page's RED section names, and no other failure. (Skipped for Q3 and G4: their RED traps the process.)
- [ ] **Step 5: Fix** `python3 docs/superpowers/plans/2026-10-15-state-sync-fixes/apply_fix.py . <ID> --prod`.
- [ ] **Step 6: GREEN** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`. Expected: exit 0, `Executed N tests, with 0 failures`. If the count differs, list the new test names from the log and reconcile before going on.
- [ ] **Step 7: Commit** `git add -A submodules/TelegramCore` and commit with the page's message.

---

### Task 1: Q13 — pollDifference result lost by deliverOn reordering (main path)
**Files:** `Sources/State/AccountStateManager.swift` (pollDifference: trailing `deliverOn` removed, handler hops with `queue.async`); `Tests/StateSync/PollResultLossCharacterizationTests.swift` (pin flipped). **Interfaces:** produces the local `handleResult` closure inside pollDifference's case that Task 2 edits around. **N = 344.** Page: `fix-Q13.md`.

### Task 2: Q1 — the differenceTooLong reset never ends the poll cycle
**Files:** `AccountStateManager.swift` (new `private func finishPollCycle(events:)` used by the final-difference branch and the reset completion); `DifferenceCharacterizationTests.swift` (flow-3 pin flipped, one new test). **Interfaces:** produces `finishPollCycle(events: AccountFinalStateEvents)`, consumed by Task 3. **N = 345.** Page: `fix-Q1.md`.

### Task 3: Q2 — AUTH_KEY_DUPLICATED abandons the poll cycle
**Files:** `AccountStateManager.swift` (skip branch calls `finishPollCycle`); `DifferenceCharacterizationTests.swift` (new test). **Consumes:** Task 2's `finishPollCycle`. **N = 346.** Page: `fix-Q2.md`.

### Task 4: Q11 — account reset never completes on dialogsNotModified
**Files:** `Sources/State/ResetState.swift` (`.complete()` instead of `.never()`); `StateSyncApi.swift` (one factory); `DifferenceCharacterizationTests.swift` (new test). **N = 347.** Page: `fix-Q11.md`.

### Task 5: Q12 — async channel reset events stall an idle queue
**Files:** `AccountStateManager.swift` (`startFirstOperation()` at the end of the channel-reset replay completion); `ChannelSyncCharacterizationTests.swift` (Q12 part of flow 10 flipped). **N = 347.** Page: `fix-Q12.md`.

### Task 6: Q4 — a batch with a session reset commits but drops its events
**Files:** `AccountStateManager.swift` (processUpdateGroups' shouldPoll branch queues the full events); `PushCharacterizationTests.swift` (flow-7 pin flipped). **N = 347.** Page: `fix-Q4.md`.

### Task 7: Q13 (notification extension) — standalonePollDifference can lose its Bool
**Files:** `AccountStateManager.swift` (standalonePollDifference: trailing `deliverOn` removed, explicit hop inside the last `mapToSignal`); `PollResultLossCharacterizationTests.swift` (one operator-shape test in `DeliverOnOrderingCharacterizationTests`). **N = 348.** Page: `fix-Q13-extension.md`.

### Task 8: Q3 — the notification extension traps on differenceTooLong
**Files:** `AccountStateManager.swift` (standalonePollDifference returns "done" and logs); `DifferenceCharacterizationTests.swift` (new test in `NotificationExtensionPollCharacterizationTests`). **Skip Step 4 (RED traps).** **N = 349.** Page: `fix-Q3.md`.

### Task 9: G4 — a folder peer in a pinned-dialogs update traps
**Files:** `Sources/State/Sync/UpdateInterpreter.swift` (skip folder peers); `StateSyncApi.swift` (four factories); `PushCharacterizationTests.swift` (two new tests). **Skip Step 4 (RED traps).** **N = 351.** Page: `fix-G4.md`.

### Task 10: R1 — AccountFinalStateEvents.union drops fields
**Files:** `Sources/Account/AccountIntermediateState.swift` (union with an explicit policy per field); new `Tests/StateSync/AccountFinalStateEventsUnionTests.swift`. **N = 354.** Page: `fix-R1.md`.

### Task 11: R2 — branch/merge duplicates alerts per polled channel
**Files:** `AccountIntermediateState.swift` (`branch()` starts the three appended lists empty); new `Tests/StateSync/BranchMergeTests.swift`. **Must land before Task 16** (G1 adds polls). **N = 357.** Page: `fix-R2.md`.

### Task 12: R6 — story events lose the merged min-story fields
**Files:** `Sources/State/Sync/StateReplay.swift` (the event carries the stored item); new `Tests/StateSync/StoryUpdateEventTests.swift`. **N = 358.** Page: `fix-R6.md`.

### Task 13: C2 — channel polls and resets drop the reply targets they fetched
**Files:** `Sources/State/Sync/ChannelPolling.swift` (three sites pass `resultingState`); `ChannelSyncCharacterizationTests.swift` (flow-11 pin flipped, new tests). **N = 361.** Page: `fix-C2.md`. **Mandatory before Step 4:** `testChannelResetStoresFetchedReplyTarget` avoids `drainOperationQueue()` because, when it was designed, Q12 left the queue stalled after an async reset replay. Task 5 fixed Q12, so after its `isUpdating` wait add a `drainOperationQueue()` and replace the comment explaining the omission; a drain that still hangs there is a finding to report, not to work around.

### Task 14: C3 — forum history fills drop fetched reply targets
**Files:** `Sources/State/Holes.swift` (thread arm passes the merged peers and fetched messages); new `Tests/StateSync/ForumHistoryFillTests.swift`. **N = 362.** Page: `fix-C3.md`.

### Task 15: C11 — chat-list thread resolution never matches bot forums
**Files:** `Sources/State/Sync/SyncResolve.swift` (`fetchedChatList.peers.get`); new `Tests/StateSync/ChatListForumThreadsTests.swift`. **N = 365.** Page: `fix-C11.md`.

### Task 16: G1 — updates for channels with unknown state never schedule a poll
**Files:** `Sources/State/Sync/UpdateInterpreter.swift` (seven sites through one local `requestChannelPoll`); `ChannelSyncCharacterizationTests.swift` (flow-9 pin flipped, new test). **Consumes:** Task 11 landed. **N = 367.** Page: `fix-G1.md`. **Mandatory before Step 4:** `testUpdateForChannelWithoutStateInDifferenceResetsChannel` was designed against code where Q12 (Task 5) was still open (the researcher noted it "ends with Q12's unstarted events"). Read its final waits and assertions and confirm none depends on the queue staying stalled after the async reset replay; with Task 5 landed the reset's events start the queue by themselves, so where the test avoided `drainOperationQueue()` for that reason, add the drain and assert what the drained queue delivers. Record what you checked in the commit message.

### Task 17: G2 — qts/seq duplicates and in-order updatesCombined treated as holes
**Files:** `Sources/State/Sync/SyncSequencing.swift`, `Sources/State/UpdateMessageService.swift`; `PushCharacterizationTests.swift` (two pins flipped, new test); `StateSyncApi.swift` (doc comment). **N = 370.** Page: `fix-G2.md`.

### Task 18: Documentation and final verification

**Files:** `docs/state-sync-audit-2026-10.md`, `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, `docs/superpowers/reports/2026-10-15-state-sync-q13-poll-result-loss.md`, `submodules/TelegramCore/Tests/StateSync/StateSyncTestCase.swift`, `CLAUDE.md`.

- [ ] **Step 1: Audit.** In section 9, append to each fixed row's summary " **Fixed** in <short sha> (2026-10-15)." for G1, C2, C3, Q3, Q4, Q1, Q2, Q11, G2, R1, R2, R6, C11, G4, Q12 and Q13 (Q13: both commits). In section 8 (invariants), update the rows these fixes make hold ("Every committed replay's events are delivered once" — still not, because of C1/Q9; "A channel with unknown pts that receives an update gets polled" — now enforced by the poll request; "Every poll cycle ends with isUpdating = false" — now holds).
- [ ] **Step 2: Spec.** Section 3's DifferencePolicy table: `differenceTooLong` for `.notificationExtension` becomes "done, nothing written; the app resets (Q3 fixed)". Section 2 seams 1 and 2: they now encode the FIXED rules (pts/qts/seq skip `local >= end`, updatesCombined `count = seq - seqStart + 1`; channel poll request inserts), not the old bugs.
- [ ] **Step 3: followups.md.** Mark "Fix Q13 before the seam work" done (commits); keep the rest.
- [ ] **Step 4: Q13 report.** Add a status line under its header note: fixed in <sha> (main path) and <sha> (extension).
- [ ] **Step 5: StateSyncTestCase.swift** header comment: the tests now pin fixed behaviour for the ids fixed here; list the ids still pinned as defects (Q5, Q8).
- [ ] **Step 6: CLAUDE.md.** The Tests/StateSync sentence says a stall with only `updates.getDifference` logged is Q13; replace that clause by "every StateSync class passes 20 runs in a row; a stall is a regression".
- [ ] **Step 6b: Why `pts_total_limit` is unset (owner, 2026-10-15).** The client deliberately sends no `pts_total_limit`, so the server answers `differenceTooLong` only for very large gaps: the account reset that follows (`_internal_resetAccountState`) leaves the locally stored messages of regular (non-channel) chats in place without revalidating them (channels have `invalidatedPts` + `ChannelMessageStateVersionAttribute`, regular chats have nothing equivalent), so edits made during the gap stay stale and messages deleted during the gap stay stored. Stage 1 removed the `if !"".isEmpty { … ptsTotalLimit = 1000 }` toggle that was the only trace of this decision. Record it:
  - a comment (comment only, no code change) at the `updates.getDifference` call in `pollDifference` and in `standalonePollDifference` (`AccountStateManager.swift`): `pts_total_limit` is intentionally not sent; a `differenceTooLong` reset leaves non-channel messages unrevalidated (stale edits, deleted messages kept), so do not enable it before regular chats can be revalidated after a reset; the server still answers `differenceTooLong` on its own for very large gaps;
  - the audit: a new row **Q14** (Medium) in section 9 — "the differenceTooLong account reset does not revalidate messages stored in regular (non-channel) chats: edits made during the gap stay stale and messages deleted during the gap stay stored; why the client sends no pts_total_limit (owner, 2026-10-15)", evidence `ResetState.swift`, `HistoryViewStateValidation.swift` (channels only); in section 6 step 2 replace "(M:857-863 is dead code)" by the reason; in section 11 replace the lever "send `pts_total_limit` deliberately rather than never" by "`pts_total_limit` stays unset until regular chats can be revalidated after a reset (Q14)";
  - `followups.md`: under "Design decisions" add the constraint for the optimization task: no change may make `differenceTooLong` more likely (pts_total_limit, smaller limits) until Q14 is solved; revalidating regular chats after a reset is a prerequisite.

- [ ] **Step 7: Verify.** `run-make.sh test` → `Executed 370 tests, with 0 failures`; `run-make.sh build` → exit 0; every StateSync test class 20 times (`--test_filter=<Class> --runs_per_test=20`, as in the foundation plan's final fix wave): all pass, no stall. Classes: ScriptedNetworkTests, StateSyncFixtureTests, DifferenceCharacterizationTests, NotificationExtensionPollCharacterizationTests, PushCharacterizationTests, ChannelSyncCharacterizationTests, StateBarrierCharacterizationTests, PollResultLossCharacterizationTests, DeliverOnOrderingCharacterizationTests, AccountFinalStateEventsUnionTests, BranchMergeTests, BranchMergePushTests, StoryUpdateEventTests, ForumHistoryFillTests, ChatListForumThreadsTests.
- [ ] **Step 8: Commit** `docs: record the stage-7 fixes` (docs and the test header only).
