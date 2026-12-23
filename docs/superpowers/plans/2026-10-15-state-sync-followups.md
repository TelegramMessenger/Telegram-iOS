# State Sync Follow-ups Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Do every concrete fix, test pin and dead-code removal left in
`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md` by the stage-7 fixes and the differenceTooLong
work, with the owner's four decisions (D1-D4), before the refactor's stages 3-6.

**Architecture:**
- **Behaviour-neutral clean-ups first (D1-D5):** dead code, one shared ghost-tail confirm step, lazy log formatting.
- **History fills and Postbox (A1-A4):**
  - A1: transient errors retried until success; a definite 4xx closes nothing.
  - A2: a short-lived Postbox record of deleted ids, which no fill stores over.
  - A3: a min copy never replaces a full one.
  - A4: `getHole(containing:)` really means containing.
- **Reset, chat list and events (B1-B5):**
  - B1: archived top-0 dialogs.
  - B2: a cancellable reset backoff.
  - B3: confirmation deletions fire the received-deletion events after commit.
  - B4: the reset and the chat-list fill also respect the record.
  - B5: `updatePinnedForumTopics`'s peer is loaded.
- **Pins and test gaps (C1-C9)**, then the docs (E1).

**Tech Stack:**
- Swift (TelegramCore, Postbox);
- SwiftSignalKit;
- XCTest (`Tests/StateSync` harness, `PostboxTests`);
- Bazel through `Make.py`.

**Spec:** The owner decisions below plus the two approved specs this work completes:
- `docs/superpowers/specs/2026-10-15-difference-too-long-design.md`;
- `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, stage 7 and the parked findings.

**Appendix:** `docs/superpowers/plans/2026-10-15-state-sync-followups/`
- `task-<ID>.md`: each task's design, every edit, the full test code, the expected RED, risks and the commit message;
- `tasks-{D,A,B,C,E}.json`: the exact edits (authoritative where a page summary is shorter);
- `apply_task.py`: applies a task's edits and refuses to write anything unless each edit applies exactly once;
- `research-notes.md`: what the cross-area check found, the controller's rulings, interfaces, counts and interplay.

Branch: `refactor/state-sync`. Plan base: the commit that adds this plan.

## Owner decisions (2026-10-15, binding)

- **D1:** confirmation deletions (reset ghost tail, chat-list fill, history fills) fire the same app events as a
  received deletion.
- **D2:** Postbox keeps a short-lived in-memory record of deleted message ids, and no fill stores an answer message
  on it. Controller ruling: this also covers the reset's and the chat-list fill's own stores, and an answer older than
  the record's lifetime is fetched again instead of stored.
- **D3:** in the fill's peer merge, a min copy never replaces a full copy. Controller ruling: this covers channels
  and communities too (`keepFullChats`, one line to delete to restrict it to users).
- **D4:** a history fill's request errors:
  - transient errors (5xx, FLOOD_WAIT) are retried until success with a growing delay;
  - a definite 4xx closes nothing and is logged (audit Q15).

Accepted without change:
- `stableVersion` cannot tell local writes from server writes;
- the extra renders on fills that have candidates;
- the bounded tag read's limits;
- a partial close reached through a direct caller;
- the uncapped ghost-tail confirmation;
- a string-typed `pts_total_limit` counts as absent.

Refactor-shaped items go to stages 3-6, not here:
- `DifferenceOutcome`;
- R2's unused parameters;
- the `gapWait` / `collect` payload;
- the runner files;
- `Impl` visibility;
- `SyncChannelRecovery`;
- `standalonePollDifference`'s unused tuple elements.

## Global Constraints

- **Nothing in the state update path ever gives up,** except in a logout-type situation. Where a loop is the risk,
  wait with a growing delay and never stop.
- **The notification extension never performs a reset.**
- **TelegramCore and Postbox are shared with Telegram-Mac:**
  - no UIKit or Display;
  - no new availability-gated API;
  - public API changes in place only;
  - existing persisted encodings stay byte-identical;
  - additive APIs are fine.
- **Builds use `-warnings-as-errors`.**
- **`Queue.async` and `deliverOn` run inline when already on the target queue.** This is load-bearing.
- **Avoid the Swift 6.4 miscompile shape:** a local `let` closure with a `[weak x]` capture list that also captures
  a mutable local and never escapes.
- **No new Postbox import and no new `.postbox` access outside the allow-lists**
  (`build-system/Make/PostboxImportCheck.py`).

## Review Focus

Five failure modes that no task's tests exercise, most likely first (`research-notes.md`, "Review Focus"):
1. **A refetch loop under a long incident (A2 × B4 × A1).**
   - A fill, reset or chat-list fill whose wait passes 270 s writes nothing and fetches again.
   - Since the G-B fix round a reset or chat-list fill keeps such an attempt's ghost-tail confirmation and waits 1 s,
     doubling to 60 s, before each restart in a row, so one slowed by its confirmation converges.
   - Expected: it keeps trying and eventually stores.
   - Watch for: holes that stay "loading" through an incident, and a reset that repeats `getDialogs`.
2. **A1 under a sustained 5xx incident.**
   - Every fill that hits a 5xx stays pending and retries every 5 s, where before each one failed once and was retried
     after 20 s.
   - A hole manager's fill retries for the session (the hole manager never drops a pending fill; it is disposed only
     at teardown), so the number of retrying fills grows with every chat opened during the incident until it ends.
   - Expected: no request storm beyond one retry per fill per 5 s.
3. **A hole closed over a message the server still has (A2, and B4 for the chat-list preview).**
   - The record matches by requested id, global id and range, and every requested id is recorded.
   - Today every recorded deletion is a server verdict. Any new local-only deletion path breaks that assumption.
4. **D1's events at scale (B3 × B1).**
   - A top-0 chat's whole stored history is deleted in one transaction.
   - If that chat is open, its bubbles all animate the deletion at once.
   - The ids stay in `messagesRemovedContext` for the session.
5. **A chat that leaves the list (B4).** A user chat whose only stored message was a top message deleted during the
   reset leaves the list until its next message, as after a received deletion.

## How every task runs

All commands run from the worktree root.
- **Apply:** `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . <ID> --check|--tests|--prod`.
- **TelegramCore tests:** `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`.
- **Postbox tests:** `bash /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/run-postbox.sh`
  (a copy of `run-make.sh` with `--target //submodules/Postbox:PostboxTests`).

Every task follows the same procedure:
1. Read the task page in full.
2. `--check`.
3. `--tests`.
4. **RED,** exactly as the page states. It is one of:
   - **compile-RED:** the build error naming the new symbols is the expected RED;
   - **assert-RED:** the named tests fail on the named assertions;
   - **none:** for a behaviour-neutral task or a pin of behaviour that is already correct, the suite stays green.
5. `--prod`.
6. **GREEN:** both suites at the counts below.
7. Commit with the page's message.

Rules for the implementer:
- Nothing was compiled before execution; the first build is the real compile check. Fix compile errors minimally,
  in the spirit of the page, and report each one.
- Never weaken an assertion.
- If a test fails for a reason the page does not explain, investigate and report it.
- The shell refuses `git -C`, `source ~/.zshrc` and compound one-liners. Use scripts under the scratchpad.

## Tasks

`TC` is TelegramCoreTests and `PB` is PostboxTests, the counts after each task's GREEN in plan order. HEAD is 441 / 193.
The G-A fix round (after B5) added 4 TelegramCore tests, so the counts from C1 on are 4 higher than first planned;
the G-B fix round (after the G-A one) added 4 more, so they are 8 higher.

| # | ID | Title (page) | Files (main) | TC | PB |
|---|---|---|---|---|---|
| 1 | D1 | Remove ContactSyncManager's unreachable isContact updates | ContactSyncManager.swift | 441 | 193 |
| 2 | D2 | Drop the write-only `HoleFromPreviousState.validateChannelPts` | AccountIntermediateState.swift, ChannelPolling.swift, SyncResolve.swift | 441 | 193 |
| 3 | D3 | Drop the `channelPts` aliases in pollChannel | ChannelPolling.swift | 441 | 193 |
| 4 | D4 | One ghost-tail confirm step for the reset and the chat-list fill (`confirmStoredMessagesAboveTopMessages`) | StoredMessageConfirmation.swift, ResetState.swift, Holes.swift | 441 | 193 |
| 5 | D5 | Format the getDifference log durations only when logging is on | DifferenceChainLog.swift | 441 | 193 |
| 6 | A1 | Fill request: transient errors retried until success; a definite 4xx closes nothing (D4, Q15) | Holes.swift, HistoryFillRequestRetry.swift (new) | 446 | 193 |
| 7 | A2 | Postbox record of recently deleted messages; no history fill stores on it; an answer older than the lifetime is fetched again (D2) | Postbox: RecentlyDeletedMessages.swift (new), MessageHistoryTable.swift, Postbox.swift; HistoryFillReconciliation.swift, Holes.swift | 451 | 204 |
| 8 | A3 | The fill's peer merge never lets a min copy replace a full copy (D3; users and chats) | AccumulatedPeersFullCopies.swift (new), Holes.swift | 453 | 204 |
| 9 | A4 | `Transaction.getHole(containing:)` answers exactly the hole that contains the id | Postbox.swift, MessageHistoryHoleIndexTable.swift, MessageHistoryThreadHoleIndexTable.swift | 453 | 208 |
| 10 | B1 | Archived dialogs that come back with top_message 0 get their ghost tail confirmed | FetchChatList.swift, StoredMessageConfirmation.swift | 456 | 208 |
| 11 | B2 | A reset waiting out its backoff is cancelled when its state manager goes | AccountStateManager.swift | 457 | 208 |
| 12 | B3 | Confirmation deletions fire the received-deletion events (D1); the pipe fires after the commit (`Transaction.afterCommit`) | StoredMessageConfirmation.swift, AccountStateManager.swift, Postbox.swift, wiring | 461 | 209 |
| 13 | B4 | The reset and the chat-list fill store no message on the record; past the lifetime they fetch again (D2) | ResetState.swift, Holes.swift (`fetchChatListHole`) | 465 | 209 |
| 14 | B5 | `Api.Update.peerIds` lists `updatePinnedForumTopics`'s peer (load-only in `SyncSnapshot.swift` since the G-B fix round) | the `peerIds` extension | 466 | 209 |
| 15 | C1 | Fail a test whose Postbox outlives it; symbol cites in the fixture | StateSyncFixture.swift | 474 | 209 |
| 16 | C2 | Pin in-batch pts/qts order, own-presence `processEvents`, qts acknowledgement | tests | 479 | 209 |
| 17 | C3 | Pin the five untested `requestChannelPoll` sites and the explicit-poll dedup (G1) | tests | 485 | 209 |
| 18 | C4 | Pin G2's seq-container edge cases as holes | tests | 487 | 209 |
| 19 | C5 | Pin Q4's event order under a barrier and Q9's polls during a pending channel reset | tests | 489 | 209 |
| 20 | C6 | StoryUpdateEventTests names the lost push | tests | 489 | 209 |
| 21 | C7 | Monoforum history fill test | tests | 490 | 209 |
| 22 | C8 | Tell the confirmation's channel deletion apart from a plain delete | tests | 492 | 209 |
| 23 | C9 | Scripted worker sessions; the preload (`.download`) fill confirms through its session | ScriptedServer + tests | 493 | 209 |
| 24 | E1 | Docs: what this plan completed (followups.md, the audit, CLAUDE.md) | docs | 493 | 209 |

For each task:

- [ ] **D1** — procedure steps 1-7, ID `D1`.
- [ ] **D2** — procedure steps 1-7, ID `D2`.
- [ ] **D3** — procedure steps 1-7, ID `D3`.
- [ ] **D4** — procedure steps 1-7, ID `D4`.
- [ ] **D5** — procedure steps 1-7, ID `D5`. The page's Edits summary is missing four replacement lines; the JSON is
  authoritative.
- [ ] **A1** — procedure steps 1-7, ID `A1`.
- [ ] **A2** — procedure steps 1-7, ID `A2`. Run `PostboxTests` at GREEN.
- [ ] **A3** — procedure steps 1-7, ID `A3`.
- [ ] **A4** — procedure steps 1-7, ID `A4`. Run `PostboxTests` at GREEN. Telegram-Mac: `getHole(containing:)` changes
  meaning in place, so check Telegram-Mac's callers at merge.
- [ ] **B1** — procedure steps 1-7, ID `B1`.
- [ ] **B2** — procedure steps 1-7, ID `B2`.
- [ ] **B3** — procedure steps 1-7, ID `B3`. Run `PostboxTests` at GREEN.
- [ ] **B4** — procedure steps 1-7, ID `B4`.
- [ ] **B5** — procedure steps 1-7, ID `B5`. It must land before C3.
- [ ] **C1** — procedure steps 1-7, ID `C1`. If an existing test now fails because its Postbox outlives `close()`,
  treat that as a leak to fix, not a reason to opt the test out.
- [ ] **C2** — procedure steps 1-7, ID `C2`.
- [ ] **C3** — procedure steps 1-7, ID `C3`.
- [ ] **C4** — procedure steps 1-7, ID `C4`.
- [ ] **C5** — procedure steps 1-7, ID `C5`.
- [ ] **C6** — procedure steps 1-7, ID `C6`.
- [ ] **C7** — procedure steps 1-7, ID `C7`.
- [ ] **C8** — procedure steps 1-7, ID `C8`.
- [ ] **C9** — procedure steps 1-7, ID `C9`.
- [ ] **E1** — procedure steps 1-7, ID `E1`. Replace each `<sha-XN>` placeholder with the commit of task XN. Then verify:
  - `run-make.sh test` → 493 tests, 0 failures;
  - `PostboxTests` → 209;
  - `run-make.sh build` → exit 0;
  - the full suite 20 times in a row:
    `bash /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/run-loop.sh <n> <n+19>`,
    every run `Executed 493 tests, with 0 failures`.

  Run the loop on a quiet machine. Under heavy load, run it later rather than reading a timeout as a failure.

## Known, not covered here

- `ManagedSynchronizePinnedChatsOperations` and `ChatListFiltering` also store top messages without consulting the
  record (B4 covers the reset and the chat-list fill).
- No test can force:
  - the Q13 race on the notification extension's path (it needs a production hook);
  - Q9's exact double-replay interleaving.
- The private-chat confirmation arm leaves an anchor's ephemeral replacement stored, as the replay's
  `updateDeleteMessages` does.
