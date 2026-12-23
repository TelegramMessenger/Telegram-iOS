# Lean Sync Core M5b: the rest of history (owner: approved, 2026-10-31)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the history callers still outside the core become the history machine's: the thread opener's anchored fill
(H-h), channel revalidation (spec 6.2: "a history-domain request driven by `invalidatedPts`"), and the shared-media
sparse list and calendar. Forum and saved-dialog topic lists (H-i), which are a list domain like the chat list, get
their own plan (decision 1). The world and the proofs extend to revalidation. The old path stays byte-for-byte but for
decision 0, and the key stays off by default.

**Architecture:** M5's. The history machine gains sources and one request kind (a validation batch); the Swift host
gains their executors; the callers feed wants on the core path and await their ends. The world gains unverified ids
that revalidation settles.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`, sections 3 ("History"), 6.2, 6.5, 6.7 (revalidation
runs at background priority) and 12 "M5". M5's report and its open items are where this plan starts.

## Today (the survey, 2026-10-31)

Four read-only surveys, their load-bearing claims checked against the code (marked ✓).

- **The thread opener** (`_internal_fetchChannelReplyThreadMessage`, `ReplyThreadHistory.swift:896`).
  - `getDiscussionMessage` first, unless the probe knows the thread from the cache.
  - The plan is `.sequential`, `.discussionOnly` or `.parallel`. A parallel fill asks getReplies by the channel post
    (`.threadFromChannel`, count 40, around the anchor or from the oldest) before the thread id is known.
  - The fill goes through `historyFillStore` without a `writeGuard`. `.threadFromChannel` closes nothing in the store
    itself; the opener closes the thread's holes in two later transactions:
    - after the reconcile (`:1083`);
    - in the final transaction that builds the result (`:1124`).
  - The opener reads the anchor and the filled holes back at once to build the first view.
  - The history machine does not see these fills.
- **Revalidation** (`HistoryViewStateValidation.swift`).
  - Driven by `AccountViewTracker` per view. A post is invalid when its `ChannelMessageStateVersionAttribute.pts` is
    missing or below `invalidatedPts`.
  - Runs of invalid posts are sliced into batches of 64, sent as getHistory, search or getReplies with a hash.
    `channels.getMessages` confirms the posts the answer leaves out.
  - Writes: answers are stored and stamped; confirmed-gone posts are deleted.
  - Since decision 0 of M5: a failed confirmation deletes nothing, answers go through D2 and `FetchedAnswerAge`, and an
    unsettled channel post waits out a backoff (M-3).
- **Sparse list and calendar** (`SparseMessageList.swift`).
  - `getSearchResultsPositions` builds the skeleton, kept in memory.
  - `loadHole` fills up to about 90 items with the old path's `fetchMessageHistoryHole`, in the tag space, outside the
    machine, with no `writeGuard`.
  - `getSearchResultsCalendar` stores its messages with a plain `addMessages(.Random)`.
- **Topic lists** (`managedForumTopicListHoles`, `ManagedChatListHoles.swift:102`).
  - One fill per entry, unbounded.
  - `getForumTopics` or `getSavedDialogs`, its page written in one later transaction.
  - No core path.

### Defects found

- **T-1 (both paths, hides history):** the final close (`ReplyThreadHistory.swift:1124`) closes each strict range one id
  too far: `rangeView` is half-open, and the reconcile close (`:1083`) subtracts 1 where this one does not ✓. A thread's
  comment just past a page is never loaded.
- **T-2:** an empty, or sparse (at most 19), `.threadFromChannel` answer closes the whole thread
  (`filledRange` 1...max), even when `getDiscussionMessage` reported comments.
- **T-3:** the opener's closes are later transactions with no age, gap or hole-addition guard. A gap added meanwhile
  can be closed over.
- **T-4:** a transient `getDiscussionMessage` error fails the open ("discussion unavailable") with no retry, while
  its fill retries for ever.
- **T-5:** a fill and an open thread context can fill the same hole at once (duplicate getReplies).
- **V-1 (both paths, hides history):** a tagged view untags every left-out post of a batch and stamps it valid without
  confirmation (`HistoryViewStateValidation.swift:991-1021`) ✓. A post left out by the page limit leaves the media tab.
- **V-2 (both paths):** `applyUpdateChannelInvalidationPts` sets the value without `max`, so an older pts lowers
  `invalidatedPts` (`StateReplay+StateAdvance.swift:47-50`) ✓.
- **V-3:** a thread's batches are never sent again while the view lives, and a thread's `notModified` stamps nothing: a
  reopened thread never converges.
- **V-4:** a left-out post the confirmation finds still exists is never stamped: it is asked again for ever (up to every
  60 s).
- **V-5:** retries happen only on a view emission; a quiet view never retries.
- **V-6:** two views of one channel validate the same posts twice. A new view starts with no backoff.
- **V-7:** no guard on the write: no gap epoch, and posts can be added inside a hole.
- **S-1 (both paths):** the calendar stores messages with no recent-deletion or age filter (`SparseMessageList.swift:832`)
  ✓: a message deleted while the request was in flight comes back.
- **S-2:** `loadHole` waits for ever on a fill that cannot be built (`.never()`): `loadingHole` stays set and every later
  `loadHole` returns at once (`:353-356`) ✓. Offline, unlimited retries do the same.
- **S-3:** a nil fill result (a definite error, an answer too old) removes the skeleton's placeholders for good.
- **S-4:** sparse fills bypass the machine's one fill per key, and use the old bounds (H-e) and no guard. Their
  reconciliation's `addHole`s make machine fills on the peer race (`raced`).
- **H-i (topic lists):** an error ends a fill for good while its entry stays tracked ✓; `SAVED_DIALOGS_UNSUPPORTED` and
  `savedDialogsNotModified` hang ✓; unbounded concurrency; the answer's pts dropped.
- **H-i, more:** a late answer replaces a topic's whole record (read state, edits from updates lost), deleted topics
  are never removed, and threads' reset holes stay open.

## Decisions (approved by the owner, 2026-10-31: decisions 0 and 1, and decision 2's recommended option)

0. **Data-hiding fixes on both paths now, outside the core** (as M5's decision 0): T-1, V-1, V-2 and S-1, each its own
   commit with a RED→GREEN test on both targets.
   - T-1: close `upperBound - 1`.
   - V-1: untag only confirmed-gone posts, as deletions are.
   - V-2: `max`.
   - S-1: the calendar's messages go through D2 and `FetchedAnswerAge`, as fills do.
   **It changes the old path**, which is why it needs your go.
1. **Two plans.** This one (M5b) moves history's remaining callers onto the history machine. Topic lists (H-i and the
   rest) become **M5c**, a list machine of M4's shape, with its own proofs: one page per peer, a global limit, backoff,
   and guards (the reset epoch, the stored boundary unchanged, the answer's age). Its commit merges per topic instead
   of replacing records, removes deleted topics, and sends its pts to the channel machine as M4's pages do.
2. **The thread opener (H-h, T-2 to T-5).** On the core path the opener's fill becomes a want of a new source,
   `opener`, ranked before views, keyed by the comments group and thread, awaited by the opener as the truth sessions
   await a fill (`historyFillEnded`, extended to return the fill's closed range).
   - When the thread is unknown, the opener runs `getDiscussionMessage` first and then the want (`.sequential` on the
     core path). Cost: one round trip on a cold open of a thread neither cached nor known from the group's copy of the
     post. The parallel fill stays on the old path only.
   - The close is the machine's guarded commit (T-3), so T-1's later closes go away on the core path.
   - An empty or sparse answer closes only what the page justifies when `getDiscussionMessage` reported comments
     (T-2): the machine's around rule gets the thread's message count as a hint.
   - `getDiscussionMessage` errors are classified as fills are: transient ones back off, definite ones end (T-4).
   - One fill per key removes T-5.
   Alternative: keep the parallel fill and give its closes the core's guard in one transaction. It is faster on cold
   opens, but it keeps a second writer of history beside the machine.
3. **Revalidation as the machine's request** (spec 6.2).
   - A view's invalid posts become wants of a new source, `validation`, ranked last (background, spec 6.7). They are
     keyed by (peer, thread, space), so all views of a channel share them (V-6).
   - The machine plans batches of at most 64, one per key at a time. A failure backs off with the account's curve on
     a timer, not only on an emission (V-5). A confirmation's error is classified as a fill's.
   - The commit is guarded by the gap epochs (V-7). It stamps the answer's posts and the left-out posts the
     confirmation finds (V-4), and stamps on `notModified` on threads too (V-3). It deletes or untags only what the
     confirmation finds gone (V-1, already fixed by decision 0).
   - Scheduled and quick-reply validation stay where they are: they are not channel history.
4. **The sparse list and the calendar.**
   - `loadHole` becomes a want of a new source, `sparse` (ranked after views, before threads), on the tag key, with
     `getHistory`'s bounds (H-e), the guarded commit and one fill per key (S-4). A fill that cannot be built ends
     (`unavailable`), freeing `loadingHole` (S-2). A nil result keeps the placeholders and asks again (S-3).
   - The skeleton's and the calendar's requests stay outside the machine: they write no holes. The calendar's writes
     take decision 0's filters.
5. **The world gains revalidation.**
   - Today `HistoryAgrees` excuses unverified ids; nothing settles them. Views of channels now want their unverified
     ids validated.
   - A validation answers the server's posts in a range and confirms the left-out ones.
   - Safety: a validation never deletes a server message, and never stamps a ghost.
   - Liveness: every unverified id a view shows is eventually settled (stored as the server's, or gone), in M4's
     chosen-run shape.
   - The opener and sparse sources need no new world steps: they are wants like a view's, and the machine's theorems
     already cover every source.
6. **The truth server gains threads and tags.**
   - getReplies and getDiscussionMessage over a world with comment threads.
   - The search kinds over tags, so thread opens, scrolled threads and media tabs run on both paths.
   - Revalidation already runs there (`validateChannels`), and runs through the machine on the core path.
7. **Gates and size.** M5's, with the new gate's shape: intermediate sizes per task and the full sizes for the final
   gate (`build-input/m5-gate-full.sh`). The core's size is measured, not gated (your "ignore the size budget").

## Global Constraints

As M5's:
- Commit per task. Push only when the owner asks. The agent runs every build itself.
- "We never abandon syncing or message history loading." The extension never resets and fills nothing.
- Safety theorems may not trail; liveness may trail only with the owner's sign-off. No `native_decide`; standard axioms
  only.
- The old path stays byte-for-byte, decision 0 aside. Swift warnings are errors. `Sources/State/` changes update
  `docs/state-sync.md` in the same commit. TelegramCore never imports UIKit.
- Gates are sized to minutes, and never two truth runs at once (the machine's 4,000-process limit). The CI Mac mini is
  off limits.
- The simulator check uses the instrumented build's launch arguments on F2DEBEEA and K2, both left on the override Off.

## Review Focus

1. **No history hidden or lost.** No core-path write closes over ids it did not fetch, untags or deletes a post the
   server still has, or stamps a post it did not see. T-1, V-1 and S-1 are fixed on both paths.
2. **No loading abandoned.** Every opener, sparse and validation want ends or retries: no `.never()`, no error ending a
   fill for good, no placeholder lost.
3. **One writer per hole.** On the core path the opener's and the sparse list's fills go through the machine's
   one-fill-per-key rule and its guarded commit.
4. **Revalidation converges.** Every unverified post a view shows is settled; threads too.
5. **Latency.** A thread opened from a cached post, and a media tab scrolled, take no more requests than today. A cold
   thread open's extra round trip (decision 2) is measured on the simulator.

## Before Task 1

- [x] Decision 0: T-1, V-1, V-2 and S-1 on both paths, RED first on the old path's target, with the intermediate gate.

## Part A: the machine and the world

### Task 1: The new sources in the machine
- [x] `opener`, `sparse` and `validation` beside `view`, `thread` and `preload`, ranked opener < view < sparse < thread <
  preload < validation; the shape flag `validates` (a revalidation batch is a confirming fill over its run; the machine
  runs it as any fill, the host reads the flag). Rows: each new rank's preemption, a batch through candidates.
  **Commit** `Lean sync core M5b: the new sources in the machine`.

### Task 2: Revalidation in the world
- [x] A viewed channel's unverified ids are wanted for validation; a validation answers the server's posts over the run
  and confirms the left-out ones; the commit stamps what the page or the confirmation found and deletes what the
  confirmation found gone, guarded by the gaps. 300 seeded sessions. **Commit** `Lean sync core M5b: revalidation in the
  world`.

### Task 3: Safety with revalidation
- [x] `history_agrees_always` with the validation commit: it never deletes a server message, never stamps a ghost.
  **Commit** `Lean sync core M5b: safety with revalidation`.

### Task 4: Liveness of revalidation
- [x] Every unverified id a view shows settles (M4's chosen-run shape). **Commit** `Lean sync core M5b: revalidation
  settles`.

## Part B: the host

### Task 5: Revalidation on the core path
- [x] `AccountViewTracker`'s channel views hand their invalid runs to the host as `validation` wants (batches of at most
  64, keyed by peer, thread and space, so views share them); the executors send the batch's request, read its
  candidates, confirm, and commit with the gap guards, stamping the answer's and the found posts, deleting or untagging
  the gone, and stamping on `notModified` on threads too (V-3 to V-7). Scheduled and quick replies stay. **Commit**
  `Lean sync core M5b: revalidation on the core path`.

### Task 6: The thread opener on the core path
- [x] The opener's fill as an `opener` want, awaited with its closed range (`historyFillEnded` extended);
  `getDiscussionMessage` first when the thread is unknown; its errors classified (T-4); an empty or sparse answer closes
  what the page justifies when the thread has comments (T-2). **Commit** `Lean sync core M5b: the thread opener`.

### Task 7: The sparse list on the core path
- [x] `loadHole` as a `sparse` want, awaited; `unavailable` ends it and frees `loadingHole` (S-2); a nil result keeps the
  placeholders (S-3). **Commit** `Lean sync core M5b: the sparse list`.

### Task 8: The truth server's threads and tags
- [x] Comment threads (getReplies, getDiscussionMessage) and tag search in the world; thread opens, scrolled threads and
  media tabs as session steps, on both paths; revalidation through the machine on the core path. **Commit** `Lean sync
  core M5b: threads and tags in truth sessions`.

### Task 9: The rulings
- [x] One RED→GREEN test per ruling on both targets where the old path differs. **Commit** `Lean sync core M5b: rulings`.

### Task 10: Size, builds, the simulator check, the review, the report
- [ ] Size measured; the final gate; the simulator check on F2DEBEEA and K2 (a cold and a cached thread open, a
  scrolled thread, a media tab scrolled, revalidation after a too-long channel), both left Off; a fresh reviewer with this
  Review Focus; the report. **Commit** `Lean sync core M5b: report`.
