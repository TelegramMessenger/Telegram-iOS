# Lean Sync Core M5: History — Implementation Plan (owner: approved as drafted, 2026-10-30)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Message-history loading becomes the core's own decisions (spec 6.5, section 12 "M5"). That covers which hole
to fill for whom and when, the request's kind and bounds, what an answer closes, the confirmation, and the guard over
the commit. Today `ManagedMessageHistoryHoles`, the preloader and the thread contexts decide all of it beside the state
manager. The world and the proofs extend to history: a stored message outside a hole is the server's, and every wanted
hole is filled. The old path stays byte-for-byte, and the key stays off by default.

**Architecture:** as M3 and M4. Part A (Lean):
- a `History` domain beside the account, channel and chat-list machines;
- the world grown to fills and confirmations over the store's holes, which it already has but nothing fills;
- the theorems extended.

Part B (Swift):
- the boundary carries history wants, requests, answers and guarded plans;
- the executors do the round trips and the writes, with `fetchMessageHistoryHole`'s request building and
  `storeAndCloseHole` extracted unchanged for both paths, as M4 extracted `writeFetchedChatListPage`;
- `ManagedMessageHistoryHoles`, the preloader and the thread contexts feed wants on the core path.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`:
- sections 3 (the "History" row), 6.2 (revalidation is a history request), 6.5, 7 and 12 "M5".

Today's behaviour:
- `docs/state-sync.md`: history fills, confirmations, invariant 14, D1-D4, and the open items.
- Pinned by `HistoryFill*Tests`, `ManagedHistoryHoles*Tests`, `Forum`/`MonoforumHistoryFillTests`,
  `PreloadFillConfirmationTests`, `StoredMessageConfirmationTests`, `ConfirmationDeletionEventTests`, Postbox's hole
  tests, and the truth server's sessions.

M4's report and its open items are where this plan starts.

## Today's history loading (the survey, 2026-10-30)

- **Views' fills.** `ManagedMessageHistoryHoles.swift` runs only while the account is master:
  - Postbox reports each tracked view's `firstHole()`: `.aroundId` while the view is loading, otherwise `.range` or
    `.aroundId`, with space `.everywhere`, `.tag` or `.customTag`, and count 100.
  - There is one pending fill per (peer, thread, space) (`LocationKey`). A newer hole under a busy key waits for that
    fill to complete.
  - A completed entry pauses 20 s; a timer reruns `update`. A nil result (a definite error, an answer too old) also
    counts as completed.
  - A fill whose view went away keeps running (the stash code is commented out). Pending fills are disposed only in
    `deinit`.
- **The request.** `fetchMessageHistoryHole` (`Holes.swift:427`): `getHistory`, `getReplies`, `getSavedHistory`,
  unread mentions, reactions and poll votes, tag search, reaction custom tags, and `getRecentLocations`. All paged kinds
  share one bounds pattern.
  - `getHistory` alone uses the corrected bounds: `max_id = end+1` upward, and `min_id = 0` around and to the bottom.
  - The other kinds still send `max_id = end` and `min_id = 1`, the open item from the truth-server run.
  - Transient errors retry forever (`historyFillRequestRetryingTransientErrors`). A definite error ends the fill with
    nil.
- **What an answer writes.** The closed range comes from the answer alone: `aroundHoleFillRange`, the empty-answer
  rule (an empty answer closes `minMaxRange`), and the sparse thread rule. `storeAndCloseHole` then does the following,
  in one transaction:
  - drops recent deletions;
  - replaces recent edits;
  - adds the messages;
  - applies the confirmation;
  - removes the closed range;
  - re-adds holes for the parts not closed and for reopened ids;
  - for a channel filled to the top, raises `synchronizedUntilMessageId`.
  An answer older than `FetchedAnswerAge` closes nothing.
- **Confirmation** (`historyFillReconciles`): private chats and basic groups, no thread, Cloud.
  - Up to 200 stored candidates nearest the edge that the answer leaves out are checked with `getMessages`; batches
    retry every error forever (`retryRequest`).
  - The commit is guarded per message by `stableVersion`.
- **Other sources.**
  - `ChatHistoryPreloadManager` keeps 3 slots of `.messageOfInterestHole` views, in priority, unmuted, unread and index
    order, and fills with count 60 through the worker session.
  - `ReplyThreadHistoryContextImpl` fills the first global hole whose `threadId` matches.
  - `_internal_fetchChannelReplyThreadMessage` runs its own fills and a separate `removeHole`.
  - `SparseMessageList` and the calendar fill tag ranges and store search positions.
  - Forum topic-list holes (`ManagedForumTopicListHoles`) fill every entry concurrently.
  - `HistoryViewStateValidation` revalidates channel messages below `invalidatedPts`.
- **What runs where.**
  - The notification extension runs none of this.
  - The share extension runs validation if a channel view opens, and the hole managers when it is the master client
    (chat import).
- **The model.** `Store.holes` and `ChannelStore.holes` exist, made only by resets and too-long answers. Nothing fills
  them. `Agrees` and `Synced` excuse ids in holes, and `Server.history` is unused.

### Defects found (each becomes a ruling below or is left with its reason)

- **H-v (data loss, both paths, not a core question):** revalidation deletes real messages on a network error.
  `HistoryViewStateValidation.swift:858-862`: when `channels.getMessages` fails, or the input channel cannot be built,
  every candidate counts as removed and is deleted. So a flood wait during revalidation after `channelDifferenceTooLong`
  deletes stored channel posts. Revalidation also writes answers with no age or recent-deletion guard, so a deletion
  that lands mid-request comes back. A persistent error re-sends on every view emission (channel path). On the thread
  path, `notModified` stamps nothing, so it never converges.
- **H-a:** fills that never complete. Missing sub-peer, an unmapped custom tag, a tag with no filter and
  `SAVED_DIALOGS_UNSUPPORTED` all return `.never()`. The (peer, thread, space) key then stays blocked for the session,
  and no restart fires.
- **H-b:** a fill whose views all went away keeps running, including a confirmation retrying forever. Spec 6.5 leaves
  cancelling it as an M5 ruling.
- **H-c:** a confirmation retries definite errors forever (`retryRequest`), so the key stays blocked and the hole open.
- **H-d:** unguarded hole close. `removeHole(closedRange)` does not check holes added while the request was in flight.
  The open path's `1...max` hole, or a reset's or too-long answer's hole, can be closed by an older answer that never
  fetched it.
- **H-e:** the other kinds' bounds are off by one (`max_id = end`, `min_id = 1`), losing one id at the edge or the
  anchor's neighbour.
- **H-f:** `ReplyThreadHistory` matches holes by `threadId` alone. It can fill another chat's topic with the same id,
  and duplicates the manager's fill of the same hole.
- **H-g:** the preloader keeps a slot after a failed or no-op fill (`isStarted` is never reset), its in-place index
  update skips the sort (stale order, more than 3 running), and it races the open chat's fill on one hole.
- **H-h:** `_internal_fetchChannelReplyThreadMessage` closes `.threadFromChannel` holes in a later transaction, outside
  the fill's age rule.
- **H-i:** topic-list fills. An error ends the fill while the entry stays tracked, so it never restarts (M4's D-d).
  `SAVED_DIALOGS_UNSUPPORTED` hangs. Concurrency is unbounded, and the `pts` is ignored.
- **H-j:** `synchronizedUntilMessageId` is raised without reading pts or `invalidatedPts`.

## Scope and the decisions this plan makes

For the owner to decide before execution:

0. **H-v now, on both paths, outside M5.** It deletes real messages today. Proposed fix:
   - a failed confirmation removes nothing (it is asked again at the next emission, after a backoff);
   - answers go through the recent-deletion filter and `FetchedAnswerAge`.
   It ships on its own commit with a RED→GREEN test on both targets, as the history-fill fixes D1-D4 did. **It changes
   the old path**, which is why it needs your go.
1. **Two plans.**
   - **M5 (this one):** the history machine for the views' fills, the preloader's and the thread contexts' wants, the
     request, the commit and the confirmation.
   - **M5b:** revalidation (beyond H-v), `SparseMessageList` and the calendar, and topic-list holes (H-i).
   M5 alone is as large as M3. Splitting keeps each one's proofs and gates sized to minutes.
2. **A `History` domain, one machine** (M4's shape).
   - **Wants** come from three sources: views (first hole per key), the preloader (3 slots, its order) and thread
     contexts (keyed by peer *and* thread, which fixes H-f). Each source has a priority: views first, then threads, then
     the preloader.
   - **Per key:** at most one running fill (request, then confirmation, then commit); the 20 s pause; failures with the
     account's backoff.
   - **A global limit** on concurrent fills, one per key as today, plus the preloader's 3. The core enforces it, so
     H-g's slot leak and order bugs go away.
3. **Today's rules first, defects as rulings**, each with a RED→GREEN test:
   - **H-a.** A request that cannot be built answers `unavailable`, which ends the fill. The key retries after the pause
     while a view still wants it ("we never abandon history loading").
   - **H-b.** A fill whose wants are all gone cancels its request; a running commit finishes.
   - **H-c.** Confirmation errors go through the core's classification: definite errors end the confirmation without
     closing (the hole stays, asked again after the pause), and transient ones back off.
   - **H-d.** A commit is guarded by the key's hole epoch. A hole added to the key since the request was planned
     (counted in the adding transaction, as M4's reset epoch) makes the answer close nothing, and the hole is wanted
     again. The messages are still stored, through the recent-deletion and edit filters as today.
   - **H-e.** The other kinds take `getHistory`'s bounds (spec 6.5).
   - **H-h.** The thread fetch's close joins the fill's commit.
   - Today's empty-answer rule and `aroundHoleFillRange` stay as they are (the server's semantics).
4. **Who writes history.** On the core path the core is the only writer of history holes from fills. These stay outside
   (M5b, M6), tolerated because they write no holes or only add them: the open path's `addHole`, the reset's and
   too-long holes (already the core's), mention, reaction and poll-vote clears, search storage, and revalidation.
5. **The world gains history.** `getHistory` fills over `Store.holes` from `Server.history` (one page of a small limit,
   several pages per hole), confirmations, a view wanting a chat's first hole, and holes added mid-fill (the H-d
   scenario).
6. **Proof shape.**
   - **Safety:** `agrees_always` keeps "outside holes"; a commit never closes a range that a hole added since its
     request covers (H-d); a confirmation never deletes a message the server still has.
   - **Liveness:** every wanted hole is filled, so `Synced` gains "a viewed chat has no hole". It is proved in M4's way:
     a chosen run, drain, then one fill from quiet.
   If a liveness theorem cannot be closed, it trails only with your sign-off.
7. **M3's follow-up 1** (view polls outliving the last view): folded into Part A here, since Part A reopens the world's
   measure anyway. Or it stays deferred.
8. **The truth server.** History fills already run on both paths, but by calling `fetchMessageHistoryHole` directly. On
   the core path they go through the core's wants, as M4 did for the chat list. Holds, opens at a message and scrolls
   stay; preload and thread steps are added.
9. **Gates sized to minutes** (as M4): world runs native, truth small 1-300 and large 1-100 on both paths, flips 1-200,
   the model diff.
10. **Size.** The core is 568,512 of 655,360 bytes, leaving 86,848. The history machine is bigger than the chat
    list's. It is measured at every task; if it would cross the budget, Task 11 shakes harder or you decide.
11. **The flip.** Both paths read and write the same history data, so a flip mid-fill ends exact. Unlike M4's
    chat-list steps, the flip sessions run with history steps on.

## Global Constraints

As M4's: commit per task, push only when the owner asks; the agent runs every build itself; "we never abandon syncing
or message history loading"; the extension never resets and fills nothing; safety theorems may not trail, liveness
only with sign-off; no `native_decide`, standard axioms only; the old path byte-for-byte (decision 0 aside); Swift
warnings are errors; `Sources/State/` changes update `docs/state-sync.md` in the same commit; TelegramCore never
imports UIKit; gates sized to minutes; the CI Mac mini is off limits; release builds only for the size measurement.

## Review Focus

1. **No history lost.** No core-path write deletes a message the server has, or closes a hole over ids it did not
   fetch. Pinned: Task 3, Task 10.
2. **Guarded commits.** A hole added during a fill survives its commit (H-d). Pinned: Task 3, Task 10.
3. **No hole abandoned, none starved.** Every wanted hole is filled eventually. A failing key or a never-building request
   does not block the others, and the preloader never holds a view's fill. Pinned: Task 4, Task 10.
4. **Invariant 14, D1-D4** hold for every fill and confirmation on the core path. Pinned: today's tests on both targets.
5. **The extensions** run no fill on the core path. Pinned: Task 3.
6. **The flip** mid-fill and mid-confirmation ends exact, with history steps on. Pinned: Task 9.

## Before Task 1

- [x] Decision 0 (if approved): the H-v fix on both paths, its own commit and gates.
- [x] Baseline on that commit (`build-input/m5-baseline.sh`): both targets whole, world runs native, model diff, truth
  small 1-300 and large 1-100 with the extension, channel and chat-list steps, flips 1-200.

## Part A: the history domain and its theorems

### Task 1: `History` in the machine
- [x] `#guard` rows for wants per source and priority, one fill per key, the pause, the request's kind and bounds
  (H-e), the answer's closed range (today's rules), the confirmation's plan and outcome, backoff, cancel (H-b), and
  `unavailable` (H-a). **Commit** `Lean sync core M5: history in the machine`.

### Task 2: History in the world
- [x] Fills, confirmations, views' wants, holes added mid-fill; 300 seeded sessions. **Commit**
  `Lean sync core M5: history in the world`.

### Task 3: Safety
- [x] Agreement through fills; the guarded close (H-d); no confirmation deletes a server message. **Commit**
  `Lean sync core M5: safety with history`.

### Task 4: Liveness
- [x] Every wanted hole filled (M4's chosen-run shape); M3's follow-up 1 if decision 7 folds it in. **Commit**
  `Lean sync core M5: liveness with history`. (Follow-up 1 moved to after Task 10: ledger.)

## Part B: the host

### Task 5: The boundary and the bindings
- [x] Wants, requests, answers and plans through the bindings; size measured. **Commit**
  `Lean sync core M5: history crosses the boundary`.

### Task 6: Fills on the core path
- [x] Executors for every request kind, sent once; the request building and `storeAndCloseHole` extracted unchanged
  for both paths; the commit guarded by the key's hole epoch; `ManagedMessageHistoryHoles` feeds wants on the core
  path. **Commit** `Lean sync core M5: history fills`.

### Task 7: Confirmations
- [x] The confirmation as the core's request (`getMessages` sent once, classified); its guarded commit, as today.
  **Commit** `Lean sync core M5: confirmations`.

### Task 8: The preloader and the thread contexts
- [x] Their wants on the core path (H-f, H-g); the thread fetch's close joins the commit (H-h). **Commit**
  `Lean sync core M5: preload and threads`.

### Task 9: The truth server
- [x] Fills through the core's wants; preload and thread steps; flips with history steps on. **Commit**
  `Lean sync core M5: history in truth sessions`.

### Task 10: The rulings
- [x] One RED→GREEN test per ruling, on both targets where the old path differs. **Commit**
  `Lean sync core M5: history rulings`.

### Task 11: Size, builds, notes, review
- [x] `SyncCoreBudgetTest`, `release_sim_arm64`, the simulator check (a chat opened at a message, scrolled up, a
  thread, preload from the chat list), the guides, the final review (a fresh reviewer, this Review Focus verbatim, every
  ruling), the report. **Commit** `Lean sync core M5: report`. (The simulator check is left to the owner: report.)

## After M5: M5b's list

The thread opener's anchored fill and its `.threadFromChannel` close (H-h, moved from Task 8: an open-path fill).
Revalidation as the core's request (beyond H-v's fix), `SparseMessageList` and the calendar, and forum and
saved-dialog topic-list holes (H-i). M6: the operation logs and read state.
