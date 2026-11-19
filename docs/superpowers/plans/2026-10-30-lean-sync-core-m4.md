# Lean Sync Core M4: The Chat List — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The chat list becomes the core's own decisions (spec 6.4, section 12 "M4"): which chat-list hole to fill, what
a dialogs page commits and under which guard, the next hole, and the account reset's dialog pages, instead of
`ManagedChatListHoles` and `fetchChatListHole` running beside the state manager and `_internal_resetAccountState`
running as a coarse legacy effect. A page's channel pts stop being written outside the core (M3's decision 4, the
second writer). The world and the proofs extend to the chat list. The old path stays byte-for-byte; the key stays off
by default.

**Architecture:** as M3. Part A (Lean): a `ChatList` domain beside the account and channel machines, its rows written
against today's rules (`docs/state-sync.md`, the chat list and the reset sections; the survey below), the world grown to
chat-list holes, the archive and pinned chats, the theorems extended (spec 7: the listed chats and their tops equal the
server's for the loaded pages). Part B (Swift): the boundary carries hole inputs, page requests and answers and guarded
page plans; the host's executors do the round trips and the interpretation (`fetchChatList`'s parsing and
`fetchChatListHole`'s writes, extracted as M3 extracted `applyChannelDifference`); `ManagedChatListHoles` feeds the core
the holes its views show on the core path; the reset's dialog page becomes a page plan of the account reset.

**Tech Stack:** as M3.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` sections 3 (the "Chat list" row), 6.4, 6.7, 7
(liveness for each watched chat-list hole; "the chat list's listed chats and tops equal the server's"), 12 "M4". Today's
behaviour: `docs/state-sync.md` (invariants 14 and 15, C5, C7), pinned by `ChatListHoleFillTests`,
`ChatListRecentDeletionTests`, `ResetGhostTailTests`, `ArchivedDialogGhostTailTests`, `ResetCharacterizationTests`,
`ChatListForumThreadsTests`. M3's plan, report and its "Follow-ups M3 left" are where this plan starts.

## Today's chat list (the survey, 2026-10-30)

- **Fills.** `managedChatListHoles` (`ManagedChatListHoles.swift:39-92`) runs one fill at a time (one `currentHole`
  slot): the first hole of each open chat-list view, highest index first, plus the latest root and archive holes when
  folders exist (then both lists page in the background). It runs while the account is service-task master, on the
  Postbox and network queues, beside `AccountStateManager`, not through its queue or the core.
- **The page** (`fetchChatList`, `FetchChatList.swift:243`): `getDialogs` limit 100 with `retryRequest` (any error,
  forever); at the top of a list `getPinnedDialogs` in parallel; on a `.general` page one archive `getDialogs` (limit 32)
  per referenced folder; then the emoji and forum-thread resolves (not retried). `dialogsNotModified` → nil.
- **The fill's write** (`fetchChatListHole`, `Holes.swift:1537-1702`), one transaction, no guard of any kind: peers,
  drafts, thread infos; tops (`.UpperHistoryBlock`) through the recent-deletion and recent-edit filters; for private
  chats and basic groups a hole above the top (invariant 14); read states; ttl and forum cached data;
  `replaceChatListHole(hole → lowerNonPinnedIndex)`; inclusions; **channel pts written whenever they differ, lower ones
  included**, `invalidatedPts` raised (C7); pinned order on a top page; summaries. An answer older than
  `FetchedAnswerAge` writes nothing and the fill restarts.
- **The account reset** (`_internal_resetAccountState`, `ResetState.swift`): one `.general` page from the top (one root
  page, the pinned chats, 32 archived), then one transaction that excludes every chat and gives it a full hole, empties
  the root and archive, stores tops through both filters, deletes the ghost tail, rebuilds the chat-list holes (root at
  `lowerNonPinnedIndex`, archive at the top), writes inclusions, channel pts (the fill's rule), pins, summaries, and the
  reply pts. On the core path it is the `resetAccount` legacy effect.
- **Beside it, not in M4:** pinned-order sync, folder sync and archive counters (operation logs, M6), forum topic-list
  holes (threads, M5), chat-info resolves of a batch (the reference stages, with M3's follow-up 2 below).
- **The model** has `getDialogs` pages (folder 0 only, no pinned) and the reset's tops as one answer covering every chat
  (`World.resetTops`); no chat-list holes, inclusion, archive, pins or folders, and `Synced` has no chat-list clause.
- **The truth server** pages `getDialogs` but answers the archive and pinned as empty; `fillChatListHoles` calls
  `fetchChatListHole` directly (root only); `compareChatList` checks listed, extra and wrong-top only.
- **Defects found** (each a ruling below or left with its reason):
  - D-a (C7): a page fetched at channel pts 100 that commits after the channel machine reached 110 lowers the stored
    pts to 100 (`Holes.swift:1659-1660`); on the core path the next guarded channel commit is rejected and polls.
  - D-b: a definite error on the fill's `getDialogs` retries forever in the manager's only slot: no other chat-list hole
    is filled, the archive included, until that view closes.
  - D-c: the pinned sync and filter chat infos store tops without the recent-deletion, recent-edit or answer-age
    filters (a pinned chat's deleted top can come back as its newest message). Left to M6 with the operation logs.
  - D-d: folder sync drops its operation on a transient error; archive counters confirm after an error; a topic-list
    fill error ends the fill while the entry stays tracked. Left to M6 / M5 with their domains.
  - D-e: the reset's pts write has no guard against a writer that moved pts meanwhile (the extension). Not verified.
  - D-f: a fill in flight across a reset commits its old hole replacement, peers and channel pts after the reset.

## Scope and the decisions this plan makes

For the owner to check before execution:

1. **Two parts, one plan**, as M3: Part A (Tasks 1–4, Lean) ends with the world proofs green over chat-list holes and
   `Proofs/Trailing.txt` empty; Part B (Tasks 5–11) ships behind the same key.
2. **A `ChatList` domain, one machine** beside the account and channel machines (M3's shape: its own object through the
   bindings, its own tokens, the host routes). Its state: the holes the views want (root, archive, a folder's), the
   running fill, its failures. The account reset's page becomes this domain's too: the account machine asks for the
   reset's page and commits the reset with it.
3. **Today's rules first, defects as rulings**, each with a RED→GREEN test (Task 10):
   - a page writes **no channel pts on the core path**: each channel's dialog pts goes to the channel machine
     (`storeChanged` when the page's pts is above the stored one, a poll otherwise, never lowering); D-a and C7 gone,
     M3's follow-up 4 with it (the account reset's channel writes feed `storeChanged` per channel);
   - a page commits **guarded by its hole**: the hole it was asked for must still be there, so a fill that crosses a
     reset writes nothing and the hole is asked again (D-f);
   - a failing page retries with the core's backoff and **holds only its own hole**: other holes are filled meanwhile
     (D-b); a definite answer to `getDialogs` is still retried (owner decision, spec 7's liveness assumption);
   - `dialogsNotModified` closes the hole and writes nothing, as today; an answer older than `FetchedAnswerAge` writes
     nothing and is asked again, as today.
4. **Who writes the chat list.** On the core path the core is the only writer of chat-list holes and of tops from
   dialogs pages (fills and the reset). The pinned sync, folder sync and filter chat infos stay outside (M6) and are
   tolerated: they write no holes; their tops are D-c's, recorded.
5. **Views are wants.** `ManagedChatListHoles` on the core path feeds the holes its views show
   (`chatListHoleWanted`/`Unwanted`) instead of filling them; the background paging with folders stays a want of the root
   and archive. The old path keeps the manager. Forum topic-list holes stay where they are (M5).
6. **M3's follow-ups folded in**: 1 (view polls outlive the last view: a Lean change in the channel machine), 2 (the
   account batch's snapshot without the channel machine's updates; its explicit channel polls move to the channel
   part's classification), 3 (an excluded channel's owed record dropped on the definite answer), 4 (decision 3). 5 (the
   barrier) stays for M7; 6 (device check) with the owner.
7. **The world gains the chat list**: chat-list holes for root and archive (pages of a small limit in the model, so
   several pages run), pinned chats, the archive's chats, views wanting holes as environment choices, the reset's page
   as one page plus holes (no longer one answer covering every chat). `Synced` gains spec 7's clause: the listed chats
   and their tops equal the server's for the pages loaded.
8. **Proof shape**: `agrees_always` extends to the chat list (every listed chat's top is the server's or above a hole
   that a fill confirms, invariants 14 and 15); liveness gains one term per wanted hole (pages left). If a liveness
   theorem cannot be closed it trails only with the owner's sign-off.
9. **Gates sized to minutes** (as M3): world runs native; truth gates with the archive and pinned chats answered;
   flips of 200.
10. **Size**: the core is 532,736 of 655,360 bytes (122 KB left). Measured at every task that grows it; if it would
    cross, Task 11 shakes harder or the owner decides.
11. **The flip**: both paths read and write the same chat-list data (holes, inclusions, tops), so a flip mid-fill or
    mid-reset ends exact (Task 9's flips).

## Global Constraints

As M3's: commit per task, push only when the owner asks; the agent runs every build itself; "we never abandon syncing
or message history loading"; the extension never resets; safety theorems may not trail, liveness only with sign-off;
no `native_decide`, standard axioms only; the old path byte-for-byte; Swift warnings are errors; `Sources/State/`
changes update `docs/state-sync.md` in the same commit; TelegramCore never imports UIKit; gates sized to minutes; the CI
Mac mini is off limits; release builds only for the size measurement.

## Review Focus

1. **No lowered channel pts.** No chat-list write on the core path moves a channel's state; a page's channel pts reach
   the channel machine and never lower its stored state. Pinned: Task 1's rows, Task 3, Task 10.
2. **Guarded pages.** A page commits only over the hole it was asked for; a reset in between makes it write nothing.
   Pinned: Task 3, Task 10.
3. **No hole abandoned, none starved.** Every wanted hole is filled eventually; a failing one does not hold the others.
   Pinned: Task 4, Task 10.
4. **Invariants 14 and 15** hold for every page and the reset: a top above the stored history keeps a hole above it for
   private chats and basic groups; recent deletions and edits are not undone by an older page. Pinned: Task 3,
   `ChatListRecentDeletionTests` on both targets.
5. **The extension** touches no chat list (it never resets, it fills no hole). Pinned: Task 3.
6. **The flip** mid-fill and mid-reset ends exact. Pinned: Task 9.

## Before Task 1

- [ ] Merge master into the branch and run the short gates; record.
- [ ] Baseline on that commit, sized to minutes (`build-input/m4-baseline.sh`): both targets whole, world runs native,
  model diff, truth small 1-300 and large 1-100 with the extension and channel steps, flips 1-200.

## Part A: the chat-list domain and its theorems

### Task 1: `ChatList` in the machine

- [ ] The failing `#guard`s, one per row (a wanted hole → its page; the page's answer → its plan: tops through the
  filters, the hole above a top for private chats and basic groups, the next hole, inclusions, pins on a top page;
  `dialogsNotModified` → close; stale → ask again; a failure → backoff, the other holes go on; channel pts → the
  channel machine; a reset's page → the reset's plan) and per ruling of decision 3; M3's follow-ups 1 and 3 in the
  channel machine. Implement; the account and channel rows unchanged. **Commit**
  `Lean sync core M4: the chat list in the machine`.

### Task 2: The chat list in the world

- [ ] The store's chat-list holes, inclusions and pins; the server's archive and pinned chats; `getDialogs` pages with
  the model's small limit and `getPinnedDialogs`; views wanting holes as environment choices; the reset's page plus
  holes; world runs native with the chat list (agreement after every step, synced after quiescence). **Commit**
  `Lean sync core M4: the chat list in the world`.

### Task 3: Safety

- [ ] `agrees_always` with the chat list (invariants 14 and 15), channel pts never lowered by a chat-list write, a page
  over a removed hole writes nothing, `extension_never_resets` and the extension writes no chat list. **Commit**
  `Lean sync core M4: safety with the chat list`.

### Task 4: Liveness

- [x] The measure gains the pages left per wanted hole; `synced_reachable` with the chat-list clause. **Commit**
  `Lean sync core M4: liveness with the chat list`.

## Part B: the host

### Task 5: The boundary and the bindings

- [ ] The chat-list machine's inputs, requests, answers and plans through the bindings (as M3's Task 5); the size
  measured. **Commit** `Lean sync core M4: the chat list crosses the boundary`.

### Task 6: Fills on the core path

- [ ] Executors for `getDialogs` (+ `getPinnedDialogs`, the archive page) sent once; `fetchChatList`'s parsing and
  `fetchChatListHole`'s writes extracted unchanged for both paths; page plans committed guarded by their hole; channel
  pts to the channel machine; `ManagedChatListHoles` feeds wants on the core path. **Commit**
  `Lean sync core M4: chat-list fills`.

### Task 7: The account reset's page

- [ ] The reset's page and write as the chat-list machine's plan with the account's reset; per-channel `storeChanged`;
  the reset's pts write guarded (D-e). **Commit** `Lean sync core M4: the reset's page`.

### Task 8: M3's follow-up 2

- [ ] The account batch's snapshot without the channel machine's updates; the explicit channel polls from the channel
  part's classification. **Commit** `Lean sync core M4: the batch's snapshot`.

### Task 9: The truth server

- [ ] The archive and pinned chats answered; fills through the core path's wants; `compareChatList` adds the archive
  and the pinned order; chat-list steps (a view opened on the archive, scrolled); gates and flips. **Commit**
  `Lean sync core M4: the chat list in truth sessions`.

### Task 10: The rulings

- [ ] One RED→GREEN test per ruling of decision 3 and per follow-up folded in, on both targets where the old path
  differs. **Commit** `Lean sync core M4: chat-list rulings`.

### Task 11: Size, builds, notes, review

- [x] `SyncCoreBudgetTest`; `release_sim_arm64` for the size; the simulator check (the chat list scrolled, the archive
  opened, a reset with the chat list on screen); the guides; the final review (fresh reviewer, this Review Focus
  verbatim, every ruling); the report. **Commit** `Lean sync core M4: report`.

## After M4: M5's list

History (spec 6.5): fills, confirmations, preload, thread and sparse-list callers, forum topic-list holes (D-d's part);
`HistoryViewStateValidation` (M3's decision 7). M6: the operation logs (pinned sync, folder sync, archive counters,
D-c, D-d's rest) and read state.
