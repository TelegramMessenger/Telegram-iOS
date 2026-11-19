# Lean Sync Core M3: Channels — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Channel sync becomes the core's own decisions (spec 6.2, section 12 "M3"): per-channel sequencing of pushed
updates, the choice between a channel poll (`getChannelDifference`) and a channel reset (`getPeerDialogs`), channel too
long, view polls, and the notification extension's channel work, all as ordinary guarded requests and commits instead
of today's legacy effects (`finalStateWithUpdateGroups`' channel stages, `ChannelResetCoordinator`, view-poll replays).
The world and the proofs extend from the account domain to every channel. The old path stays byte-for-byte; the key
stays off by default.

**Architecture:** Part A (Lean): a `ChannelSync` domain beside `AccountSync` in the core, its rows written against
today's rules (the map's "Channels", `docs/state-sync.md:653-842`), the world grown to channels, the safety and liveness
theorems re-proved per domain. Part B (Swift): the boundary carries channel inputs, requests, answers and per-channel
guarded write plans; the host's executors do the round trips and the interpretation; `ChannelResetCoordinator`, the
channel recovery stages of a pushed batch and the view-poll replays leave the core path; `AccountViewTracker` tells the
core which channels a view watches; the notification extension's channel push and inline resets run on its core.

**Tech Stack:** as M2b: Lean v4.34.1 (core tactics only), the M0/M1 Bazel rules and bindings generator, Swift 6.4 /
SwiftSignalKit / Postbox in TelegramCore, XCTest on both test targets, the truth server, the native world runs.

**Spec:** `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md` sections 3 (the table's channel rows), 4 (domains
and guards), 6.2, 6.7 (reset priorities), 6.8 (the extension), 7 (each channel a domain; a definite channel answer
removes it), 12 "M3". Today's behaviour is the map's "Channels" section, pinned by `ChannelSyncCharacterizationTests`,
`ChannelPollSiteTests` and `ChannelResetCoordinatorTests`. M2b's plan, report and ledger
(`2026-10-28-lean-sync-core-m2b/`) are where this plan starts; the survey behind it is in "Today's channel sync" below.

## Today's channel sync (the survey, 2026-10-29)

- **Polls.** One request site, `pollChannel` (`Sync/ChannelPolling.swift:362-651`): limit 100 (2 in DEBUG); CHANNEL_PRIVATE
  and CHANNEL_INVALID end as `channelUnavailable`; every other error is retried forever (`retryRequest`); a
  difference's `final` flag is never read (a partial difference is not continued, C4); `channelDifferenceTooLong` writes
  the dialog's pts and `invalidatedPts`, a hole, the top message, read state and tag summaries, and asserts when the
  dialog has no pts (C8).
- **Pushes.** `UpdateInterpreter+Channels.swift` applies the span rule per channel (skip, apply, gap); a gap or an
  unknown channel state asks for a poll, `updateChannelTooLong` asks for one unless the snapshot is already past it. A
  pushed batch polls its channels in parallel inside the batch (`SyncChannelRecovery.swift:80-154`); a difference
  resets its channels instead.
- **Resets.** `ChannelResetCoordinator` (244 lines) resets a difference's channels (and those an earlier launch left in
  `invalidatedChannels`) with `getPeerDialogs`, swallowing every error, then clears all records and replays the results
  **unverified** (C1). `ios_disable_parallel_channel_reset_v2` makes them inline. The notification extension resets
  inline and polls a pushed channel with `standalonePollChannelOnce`, replayed outside both queues.
- **View polls.** `AccountViewTracker.polledChannel` polls each watched channel every `timeout ?? 30` s and replays the
  result as `addReplayAsynchronouslyBuiltFinalState`.
- **The core today** sees channels only as legacy: span-less `.other` records, `endChain`/`chainEnded`,
  `channelResetsEnded`, `prebuiltAdded`, and `forcesPoll` after a CHANNEL_PRIVATE. Swift decides everything else
  inside the commit executors.
- **The model** has channels on the server (`Model/Server.lean`, `Answers.lean`, differential-tested) but not in the
  store, pushes every log entry as an account group (`Translate.lean:28-31`), and every world theorem assumes
  `shape.channels = []` (56 occurrences in 7 files).
- **Defects found** (each a ruling below): the unbounded retry holds a pushed batch, and with it the account's queue,
  on one failing channel; a failed reset abandons the channel (the records are cleared anyway), against "we never
  abandon syncing"; an unverified reset replay can move a channel's pts backwards (C1); a partial channel difference is
  not continued (C4); CHANNEL_PRIVATE excludes nothing, so every later gapped push repeats a poll and a getDifference;
  one channel's pts moved by a view poll rejects a whole batch, account updates included; after AUTH_KEY_DUPLICATED the
  coordinator never completes and `isUpdating` stays on.

## Scope and the decisions this plan makes

For the owner to check before execution:

1. **Two parts, one plan.** Part A (Tasks 1–4, Lean only) ends with the world proofs green per domain and
   `Proofs/Trailing.txt` empty; Part B (Tasks 5–11) ships behind the same key. Part B's Swift tasks that need no new
   bindings (the truth server's channel answers, Task 9) may run beside Part A. M3 stays on the branch (owner, 2026-10-29:
   no master merge before parity is needed); master is merged into the branch weekly with the short gates.
2. **A `ChannelSync` domain, one machine.** The core gains `channels : ChannelMap` (per channel: pts, `invalidatedPts`,
   `synchronizedUntil`, the running poll or reset, its failures, whether a view watches it, whether it is excluded) and
   the step routes channel inputs to it; the account machine's queue stays as it is. A pushed group carries its domain
   (the account or a channel with its span), so the core sequences each channel with the same `SequenceSpan` rule.
3. **Today's rules first, defects as rulings.** The rows reproduce the map, except where today abandons sync or
   corrupts state, which the project's rules forbid. Each of these is a ruling with a RED→GREEN test (Task 10):
   - a failing channel poll or reset retries with the core's backoff (as getDifference does since M2a), and never
     holds the account's queue or another channel;
   - a reset that fails is retried, and `invalidatedChannels` keeps the channel until its reset commits;
   - a partial `channelDifference` (`final` false) is continued (C4);
   - CHANNEL_PRIVATE / CHANNEL_INVALID **exclude** the channel (spec 7: the domain is removed): no polls, resets or view
     polls until the store sees it again (a dialog, a new message, joining); the store is not cleared;
   - every channel write is guarded by that channel's state only (spec 4), so one channel never rejects another's or
     the account's part of a batch, and no replay is unverified (C1 gone);
   - `channelDifferenceTooLong` without a dialog pts polls again instead of asserting (C8).
4. **Who writes channel state.** On the core path the core is the only writer of a channel's pts, `invalidatedPts`
   and `synchronizedUntil` among the sync paths (invariants 28, 29, C7). Two writers stay outside it until their phase
   and are tolerated by the guards: the account reset's channel tops (core-owned already, written in its one commit) and
   the chat-list fills (`Holes.swift:1653-1663`, M4). A guard that finds a channel moved by them polls that channel.
5. **View polls are a want, not a replay.** `AccountViewTracker` feeds `channelWatched`/`channelUnwatched` inputs on the
   core path; the core polls a watched channel every `timeout ?? 30` s (the first after 1 s) and commits the result
   itself. `addReplayAsynchronouslyBuiltFinalState` stays only for the callers that are not view polls (none found;
   kept as the legacy input). The old path keeps its tracker.
6. **The notification extension.** Its channel push (`standalonePollChannelOnce`) and its inline resets run on its own
   core under `Policy.notificationExtension`: a channel too long is handled as the app does (it is not an account
   reset); the extension still never resets the account (theorem, test).
7. **Revalidation stays where it is.** `HistoryViewStateValidation` (1188 lines) is a history-domain request (spec 6.2:
   "driven by `invalidatedPts`") and moves with M5. M3 writes `invalidatedPts` as today, so the revalidation reads the
   same data. The spec's "M3: … revalidation" becomes M5's; a ruling.
8. **The world gains channels.** `Shape.channels` non-empty (one broadcast channel and one megagroup in the long runs),
   channel states in the store, channel pushes as channel groups (`Translate.lean` fixed), `channelDifference`
   (with `final`), `channelDifferenceTooLong`, `getPeerDialogs`, CHANNEL_PRIVATE as a server move (the account leaves
   or is removed), view watches as environment choices. `Agrees` holds per domain outside holes; `pts_monotone` per
   channel except at a too-long reset (the dialog's pts, invariant 29); `deletes_only_known` per channel.
9. **Proof shape.** The 56 `shape.channels = []` hypotheses are replaced, not trailed. `agrees_always` and
   `pts_monotone` become statements over all domains; liveness gains one term per channel (its gap to the server's
   channel pts), view polls are not quiescent steps (a quiescent world watches nothing). If a liveness theorem cannot be
   closed it trails only with the owner's sign-off.
10. **Gates sized to minutes** (owner, 2026-10-29; `CLAUDE.md` "Verification runs"): world runs native on the Mac
    (Task 2 commits the `lean_exe` and its script); truth gates of hundreds of seeds with channels; flips of 200; no
    local release build except for the size measurement; the 20-run loop only if a task changes ordering.
11. **Size.** M2b's core is 461,040 of 524,288 bytes (63 KB left). The channel domain's Lean is measured at every task
    that grows it (`SyncCoreBudgetTest`); if it would cross the limit, Task 11 shakes harder or the owner decides on
    the budget, before execution continues. At Task 5 it crossed (532,736); the owner raised the budget to 640 KiB.
12. **The flip.** Both paths read and write the same channel data (`ChannelState`, `invalidatedChannels`), so a flip
    between launches with channels mid-reset ends exact (Task 9's flip sessions, extension included).

## Global Constraints

M2b's hold unchanged (Lean v4.34.1; only `propext`, `Classical.choice`, `Quot.sound`; no `native_decide`; `sorry` only in
`Proofs/Trailing.txt` with the owner's sign-off; behaviour is today's and deviations are ledgered rulings with their
costs; `Sources/State/` changes update `docs/state-sync.md` in the same commit; TelegramCore never imports UIKit; every
download carries a checksum; Swift warnings are errors; the old path byte-for-byte; commit, push only when the owner
asks; the executor runs Bazel, subagents never do). In addition:

- "We never abandon syncing or message history loading" (logout only) holds **per channel**: no error leaves a channel
  unsynced without a retry, except a definite exclusion (decision 3), which a later sight of the channel lifts.
- The notification extension never resets the account, and no extension (Siri included) runs the app's account reset.
- The key defaults to off; nothing turns the core on for anyone without the key or the Debug override.

## Review Focus

1. **Per-channel guards.** A channel write never commits over a channel state another writer moved, and never rejects
   another domain's part of a plan. Pinned: Task 3 `agrees_always` per domain; Task 10's batch test.
2. **No channel is abandoned.** Every failure path retries, or excludes on a definite answer that a later sight lifts.
   Pinned: Task 1's rows, Task 3's liveness per channel, Task 10.
3. **No unverified replay** remains on the core path (`.unverifiedChannelReset` unreachable there). Pinned: Task 6.
4. **View polls stop.** A view's unwatch stops its polls; a killed app polls nothing. Pinned: Task 7.
5. **The extension** handles a channel push and a channel too long without an account reset, within its budget.
   Pinned: Task 8, `extension_never_resets`.
6. **The flip** with channels mid-reset ends exact. Pinned: Task 9.

## Before Task 1

- [x] Merge master into the branch (the Siri and history-fill fixes come with it) and run the short gates; record.
- [x] Baseline for the gates below on that commit, sized to minutes (`build-input/m3-baseline.sh`): both targets
  whole, world 1-20000 native, model diff 1-1000, truth small 1-300 and large 1-100 with the extension, flips 1-200.

## Part A: the channel domain and its theorems

### Task 1: `ChannelSync` in the machine

**Files:** `SyncCore/SyncCore/Account/` → a new `SyncCore/SyncCore/Channels/` (`Types`, `Step`), `Boundary.lean`
(channel inputs, requests, answers, guarded plans), `SyncCore/Tests/ChannelTests.lean`, `Proofs/Account/Step.lean`.

- [x] **Step 1: The failing `#guard`s**, one per row of the map's "Channels" and per ruling of decision 3: span rule
  per channel (skip, apply, gap → poll), unknown state → poll, `updateChannelTooLong` → poll unless past it, a
  difference's channels → reset, too long → the dialog's pts and `invalidatedPts`, partial → continue, CHANNEL_PRIVATE →
  excluded, a sight → included, a failure → backoff (same curve as getDifference), view watch → a poll after 1 s and
  every `timeout ?? 30` s, unwatch → none; mirror `ChannelSyncCharacterizationTests` case by case.
- [x] **Step 2: Implement** the domain and route the inputs; the account machine's rows unchanged (its `#guard`s and
  `SyncCoreProofsCheck` green).
- [x] **Step 3: Commit** `Lean sync core M3: channels in the machine`.

### Task 2: Channels in the world

**Files:** `Model/Store.lean`, `Model/Translate.lean`, `Model/World.lean`, `Model/Run.lean`, `Model/Tests/`, a committed
native world runner (`Tools/WorldMain.lean`, `run-world-native.sh`).

- [x] **Step 1:** the store's channel states; channel pushes as channel groups; the server's channel answers in the
  world (`channelDifference` with `final`, too long, `getPeerDialogs`); CHANNEL_PRIVATE as a server move; view watches
  as environment choices; `Reachable.initial` without `shape.channels = []`.
- [x] **Step 2:** world runs (native) with channels: agreement per domain after every step, synced after quiescence.
- [x] **Step 3: Commit** `Lean sync core M3: channels in the world`.

### Task 3: Safety per domain

- [x] `agrees_always`, `pts_monotone` (per channel, the too-long exception), `deletes_only_known`, `extension_never_resets`
  over the M3 world; the 56 hypotheses gone. **Commit** `Lean sync core M3: safety per domain`.

### Task 4: Liveness per domain

- [x] `terminal_synced`, `quiescent_bounded`, `synced_reachable` with channels (decision 9); `World.bound` gains a term
  per channel; `Proofs/Trailing.txt` empty. **Commit** `Lean sync core M3: liveness per domain`.

## Part B: the host

### Task 5: The boundary and the bindings

- [x] Channel inputs (`channelPushed` spans, `channelAnswered`, `channelWatched`/`Unwatched`), effects (`sendChannel`
  requests, guarded channel plans) through the bindings; `SyncCoreContent` classifies channel updates with their spans
  instead of span-less `.other`. **Commit** `Lean sync core M3: channels cross the boundary`.

### Task 6: Polls and resets on the core path

- [x] Executors for `getChannelDifference` and `getPeerDialogs` (one request each, the core owns retries); channel write
  plans committed with per-channel guards; `invalidatedChannels` written by the core; `ChannelResetCoordinator`,
  `finalStateWithChannelRecovery` and `endChain`/`channelResetsEnded` off the core path (kept for the old path);
  `.unverifiedChannelReset` unreachable there (a test). **Commit** `Lean sync core M3: channel polls and resets`.

### Task 7: View polls

- [x] `AccountViewTracker` feeds watch/unwatch on the core path; the core's timers poll; the old tracker unchanged on
  the old path; unwatch and teardown stop polls (tests). **Commit** `Lean sync core M3: view polls`.

### Task 8: The notification extension

- [x] Channel push and inline resets on the extension's core; no `standalonePollChannelOnce` replay on the core path;
  too long handled per channel, never an account reset. **Commit** `Lean sync core M3: the extension's channels`.

### Task 9: The truth server

- [x] `channelDifferenceTooLong`, partial differences, CHANNEL_PRIVATE (kick/leave), `getPeerDialogs` failures, view
  watches as session steps; gates and flips (decision 10). **Commit** `Lean sync core M3: channels in truth sessions`.

### Task 10: The rulings

- [x] One RED→GREEN test per ruling of decision 3 and 7, on both targets where the old path differs (the test pins the
  old behaviour on the old target and the ruling on the core target). **Commit** `Lean sync core M3: channel rulings`.

### Task 11: Size, builds, notes, review

- [x] `SyncCoreBudgetTest` within the limit (decision 11); `release_sim_arm64` for the size measurement only; the
  simulator check with the DEBUG command channel (channels: a push with a gap, a view poll, a channel too long, the
  extension); `docs/state-sync.md`, `Sources/State/CLAUDE.md`, `SyncCore/CLAUDE.md`; the final review (fresh reviewer,
  this plan's Review Focus verbatim, every ruling); the report. **Commit** `Lean sync core M3: report`.

## After M3: M4's list

The chat list (spec 6.4): dialog loads and folder sync as the core's decisions; the chat-list fills stop writing
channel pts outside the core (decision 4's second writer); the account reset's dialog pages move under the same
domain.

### Follow-ups M3 left (the final review's and the report's; ledger, Task 11)

Open on the core path, each with its cost today and where it belongs:

1. **View polls outlive the last view** (review M1). After the last `unwatched`, a view poll that fails keeps retrying
   with the backoff (5 s once capped), and a view timer that fired while the channel was busy leaves `wantPoll`, so one
   more poll runs. Cost: requests for a channel no view shows. Fix: in the channel machine, a poll that a view asked for
   drops its `wantPoll` and its retries once `watchers` is 0 (`onUnwatched`, `onTimerFired`, `retry`), with the
   proofs' rows. M4, or earlier as its own small change.
2. **The account batch's snapshot still covers the push's channel updates** (review M2). `syncCoreCommitBatch` builds
   its snapshot over every pushed group, so a peer that only a channel update references, missing from the store and
   the push, rejects the account's part (`ReplayRejection.missingPeers`) and costs a getDifference; the channel updates
   also feed the account batch's reply ids, chat-info resolves and explicit channel polls. The old path rejects the whole
   batch alike. Fix: snapshot over the groups without the channel machine's updates, and move the explicit channel polls
   to the channel part's classification. M4 (the chat-info resolves move with the chat list).
3. **An excluded channel stays owed.** A difference that names an excluded channel writes it owed
   (`invalidatedChannels`); the reset never commits, so each launch tries it once and excludes it again. Cost: one
   getPeerDialogs per launch per such channel. Fix: drop the record when the channel is excluded on a definite answer,
   and let a sighting ask again.
4. **No per-channel `storeChanged`** (review M3). The account reset's channel writes reach the channel machine only
   through its guards (a rejected commit, then a poll); the model's world feeds `storeChanged` per channel. Cost: one
   rejected commit and a poll per moved channel. M4, with the account reset's dialog pages.
5. **The barrier waits for the account only** (review M4). `pollStateUpdateCompletion` can pass while a pushed channel
   post is committing (a background wake may suspend first; nothing is lost). Decide in M7 (priorities) whether the
   barrier should wait for named channels.
6. **Not checked on a device**: the extension's channel notification (the test account's channels are muted); add a
   channel to M2b's device checklist.
