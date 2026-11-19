# State-sync follow-ups: cross-area check

What the cross-area check found after the four drafting areas wrote their tasks (2026-10-16), on HEAD 2ffe3d39aa
(branch `refactor/state-sync`), and what the controller's rulings changed afterwards (same day; "Revisions" below).
Source list: `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`. Owner decisions D1-D4 and the
owner rules are in the task pages; the task pages and `tasks-{D,A,B,C,E}.json` are the plan.

Plan order: D1-D5 (dead code, cosmetics), A1-A4 (fill and Postbox), B1-B5 (reset, chat list, deletion events,
`updatePinnedForumTopics`), C1-C9 (harness and pins), E1 (docs). One commit per task. Apply each task with
`python3 apply_task.py <repo root> <ID> --tests`, then `--prod` (E1 has `--prod` only).

## Revisions (controller rulings, 2026-10-16)

Implemented exactly as ruled; everything else stays as drafted.

1. **D2 for the reset and the chat-list fill: new task B4** (after B3). Both stores (`_internal_resetAccountState`,
   `fetchChatListHole`) filter the dialogs' top messages (`.UpperHistoryBlock`) and the reply targets through A2's
   filter. A skipped top message leaves the chat's hole over that range (the reset's whole-history hole stays
   `1 ... Int32.max - 1`; the fill leaves the holes as they were), so the chat's next history fill reconciles it; the
   chat-list entry takes its index from the newest message still stored, as after a received deletion right after
   the store (a user chat with no other stored message leaves the list until its next message; passing the deleted
   message's date as `minTimestamp` was rejected). +4 tests: the two D2 cases (the reset's deletion is interactive,
   because a pushed update waits behind the poll cycle the reset runs in; the fill's is a pushed
   `updateDeleteMessages`) and the two age-bound cases below.
2. **A2's record lifetime vs never-give-up waits (A2 revised, B4 too).** `enum FetchedAnswerAge`
   (`HistoryFillReconciliation.swift`): `maximum` = lifetime − `min(30 s, lifetime / 2)` = 270 s, an internal
   `static var` tests shorten (and restore), on the record's clock (`systemUptime`). The record's lifetime is public
   and read-only: `Transaction.recentlyDeletedMessagesLifetime` (TelegramCore tests import Postbox without
   `@testable`, so an internal Postbox static could not be shortened from them; the bound is what they shorten).
   - A history fill takes `answeredAt` when its request answers; `storeAndCloseHole` returns nil before writing
     anything when the answer is past the bound (logged), the forum path then skips its follow-up store, the plain
     path starts no follow-up. Nil reaches `ManagedMessageHistoryHoles`, which fetches again after its 20-s pause;
     the direct callers treat it as any nil (`SparseMessageList` maps it to `[]` and drops that subrange from its
     list instance; the Postbox hole stays and the chat view refills it).
   - The plain path's detached follow-up times itself from its start and, past the bound, stores nothing and starts
     again (`startReferencedDataFollowUp`, a local function).
   - The reset's refetch is the same reset fetching again: it neither waits for nor advances `pollDifference`'s
     consecutive-reset backoff. The labeled tuple `(fetchedChats:, fetchStartedAt:)` through `deferred`/`map` is the
     first spot a type-check could trip (fallback: a private struct).
   - B4: the reset and the chat-list fill time themselves from the page's first request (`deferred`); past the bound
     the transaction writes nothing and the function starts again. Nothing gives up.
   - The filter was renamed `fetchedMessagesWithoutRecentDeletions(transaction:messages:logTag:logPrefix:)`, since B4
     uses it too. Tests: A2 +1 (a held confirmation released past the shortened bound: nil, nothing stored, no
     confirmation applied, hole kept; asked again, the fill stores), B4 +2.
3. **B3: the pipe fires after the commit.** New additive Postbox API `Transaction.afterCommit(_:)`: `PostboxImpl`
   keeps the actions and runs them at the end of `internalTransaction`, after `valueBox.commit()`, before the
   transaction's result is delivered (an action must not wait for the Postbox nor start one of its transactions
   synchronously). The registry's report closure gets the transaction; the manager adds the ids to
   `messagesRemovedContext` inside the transaction (unchanged) and defers `deletedMessagesPipe` with `afterCommit`.
   Tests: +1 TelegramCore (the applier inside a test transaction kept open 0.5 s: no delivery while open, one after);
   +1 PostboxTests (`TransactionAfterCommitTests`: order body → actions → result, transaction closed in the action).
   A read at delivery time could not tell the difference (it waits behind the transaction), so the receiver-side
   test watches for a delivery while the transaction is still open.
4. **New task B5: `updatePinnedForumTopics` in `Api.Update.peerIds`.** One case returning the update's peer. B5 is
   ordered before C3 so its test is the RED one: C3 keeps its with-chats pin (green before and after B5), and its doc
   comment and page now say B5 covers the without-chats case. +1 test.
5. **E1 (docs, last).** 30 replacements: 25 bullets of `followups.md` marked done, pinned, or already done, each with
   its task and a `` `<sha-XN>` `` placeholder (the executor replaces each, backticks included, with the plain hash of
   task XN's commit, then greps for `<sha-`; E1's page says so); the audit's Q15 row and the three dead-code lines (:279, :291, :295); one
   clause in CLAUDE.md's `Tests/StateSync` sentence (C1's retention check). Refactor-shaped items stay open.
6. **A3**: the channel/community extension is now stated as a decision; the code calls two helpers
   (`keepFullUsers`, `keepFullChats`), so restricting the rule to users is deleting one line.
7. **A4**: a Telegram-Mac risk line: the public `Transaction.getHole(containing:)` changes meaning in place.
8. **G-A fix round (2026-10-16, review of A1-A4).** `ManagedMessageHistoryHolesContext.deinit` disposes every pending
   fill (`clearDisposables()`): it used to release their `MetaDisposable`s undisposed, so a fill stuck on a transient
   error kept retrying after the account was torn down or resigned master, holding the Postbox and the network.
   Teardown is not giving up; a pending fill whose hole left the view still retries for the session (the stash/discard
   path in `update(entries:)` stays disabled, as in 4ffc6367bb). A1's classification: a `TL_` text
   (`TL_VERIFICATION_ERROR`, `TL_PARSING_ERROR`, any other) is definite under any code, checked first. +4 TelegramCore
   tests (`ManagedHistoryHolesTeardownTests`, an unreadable answer in `HistoryFillRequestErrorTests`, A2's follow-up
   restart and the forum path's stale nil), so every count from C1 on is 4 higher.
9. **G-B fix round (2026-10-16, review of B1-B5).**
   - **B5's peer is load-only.** `Api.Update.peerIds` also becomes `AccountInitialState.peerIds`, which
     `verifyTransaction` requires, so an `updatePinnedForumTopics` for a channel neither stored nor in the batch's
     `chats` made the replay refuse the batch: a getDifference loop with no delay on the difference path, one extra
     getDifference for a push with an order. The case left `Api.Update.peerIds`; `SyncSnapshot.swift` lists the peer
     (no order only) in `initialStateWithPeerIds`'s new `loadOnlyPeerIds`, loaded with its channel pts when stored and
     never verified.
   - **B4 converges and backs off.** A reset or chat-list fill whose answers are past `FetchedAnswerAge.maximum`
     applies its ghost-tail confirmation (version-guarded, so safe at any age) and nothing else, and each restart in a
     row waits `FetchedAnswerAge.staleRestartDelay(n)` first (1 s doubling to 60 s; `staleRestarts` counts them). An
     attempt slowed by an uncapped confirmation used to be discarded whole and redone in full, forever.
   - **Small items.** `Transaction.afterCommit` asserts it runs on the Postbox queue and says that the actions run
     after `valueBox.commit()` (there is no rollback); `addAfterCommitAction` moved below `PostboxImpl`'s stored
     properties; a test pins the registry's per-media-box keying across two accounts.
   - +4 TelegramCore tests (two in `PinnedForumTopicsPeerTests`, one in `ChatListRecentDeletionTests`, one in
     `ConfirmationDeletionEventTests`), so every count from C1 on is 4 higher again.

## Per-area summary

### Area D: dead code and cosmetics (no behaviour change, +0 tests)

| Task | What | Files |
|---|---|---|
| D1 | Remove `ContactSyncManager.addIsContactUpdates` and its `.updateIsContact` operation | `State/ContactSyncManager.swift` |
| D2 | Remove the write-only `HoleFromPreviousState.validateChannelPts` (parameter, 3 call sites, the `resetChannels` local) | `Account/AccountIntermediateState.swift`, `State/Sync/ChannelPolling.swift`, `State/Sync/SyncResolve.swift` |
| D3 | Remove the two `let channelPts: Int32 = pts` aliases in `pollChannel` | `State/Sync/ChannelPolling.swift` |
| D4 | One ghost-tail confirm helper for the reset and the chat-list fill: `ConfirmedGhostTail` and `confirmStoredMessagesAboveTopMessages(postbox:network:accountPeerId:fetchedChats:logPrefix:)`, appended to `StoredMessageConfirmation.swift` | `StoredMessageConfirmation.swift`, `ResetState.swift`, `Holes.swift` |
| D5 | Getdifference log durations are formatted only when logging is on (`differenceLogElapsed(since:)` inside the autoclosure) | `State/DifferenceChainLog.swift` |

`HoleFromPreviousState` stays as an empty struct; reshaping the map belongs to stage 3 (R2). D4 adds one log line
to the chat-list fill (`chat list hole fill: confirming N stored message(s) above the fetched top messages`).

### Area A: history fills and Postbox

| Task | What | Tests |
|---|---|---|
| A1 | History-fill requests (D4, audit Q15): a transient error (5xx, any `FLOOD_*`, any code outside 400...499) is retried until success, 0.2 s more each time, at most 5 s apart; a definite answer (4xx other than a flood wait, or `CHANNEL_PRIVATE` under any code) closes nothing and is logged. New `HistoryFillRequestRetry.swift`. | +5 TelegramCore |
| A2 | Postbox keeps an in-memory record of what was deleted in the last 5 minutes (`RecentlyDeletedMessages`, 10k ids/global ids, 64 ranges, uptime clock); new public `Transaction.wasMessageDeletedRecently(_:)` and `Transaction.recentlyDeletedMessagesLifetime`. Every history fill (plain and candidate paths, and the reply-target follow-up) skips answer messages on that record (D2). An answer past `FetchedAnswerAge.maximum` (270 s) when it would be stored is not stored: the fill returns nil; the follow-up starts again. | +11 Postbox, +5 TelegramCore |
| A3 | The fill's answer/confirmation peer merge never lets a min copy replace a full copy (`AccumulatedPeers.unionKeepingFullCopies(with:)`, new `AccumulatedPeersFullCopies.swift`). Users per D3; channels and communities by decision (one line to remove). | +2 TelegramCore |
| A4 | `Transaction.getHole(containing:)` answers exactly the hole that contains the id (it asks the index from `id - 1`: the index misses a hole ending exactly at the id); the hole index's `containing` and `getThreadIndexHole` keep "the first hole whose upper bound is strictly above the id", documented and pinned. Revised at execution (controller ruling, option (a)). | +4 Postbox |

### Area B: reset, chat list, deletion events

| Task | What | Tests |
|---|---|---|
| B1 | Archived dialogs of a `.general` page: `fetchChatList` merges their `topMessageIds`; the top-0 rule loops over `chatPeerIds` plus `peerGroupIds.keys`. A top-0 archived dialog gets its ghost tail confirmed by the reset and the root chat-list fill. | +3 (2 RED, 1 guard) |
| B2 | A reset waiting out its backoff is held in `Impl.accountResetDisposable` (MetaDisposable), disposed only in `Impl.deinit`, so it is cancelled when the manager goes. | +1 RED |
| B3 | Confirmation deletions fire the received-deletion events (D1): `applyStoredMessageConfirmation` reports its deleted ids and its transaction to `StoredMessageConfirmationDeletionReporters` (process-wide, keyed by the account Postbox's media box); each `AccountStateManager` registers in `init`, unregisters in a new `deinit`, adds the ids to `messagesRemovedContext` (both sets, inside the transaction) and puts them on `deletedMessagesPipe` once the transaction has committed (new `Transaction.afterCommit`). No fill or caller changed. | +4 RED TelegramCore, +1 Postbox (compile-RED) |
| B4 | D2 for the account reset and the chat-list hole fill: top messages and reply targets on the record are not stored (the hole stays, the preview is the newest stored message); answers past `FetchedAnswerAge.maximum` write nothing and the reset/fill starts again. | +4 RED |
| B5 | The snapshot's load-only peers list `updatePinnedForumTopics`'s peer (not `Api.Update.peerIds`), so its G1 poll finds a stored channel without the container's `chats`. | +1 RED |

### Area C: harness and pins

| Task | What | Tests |
|---|---|---|
| C1 | `StateSyncTestCase.tearDown` fails a test whose Postbox outlives `close()` unless `retainedPostboxAtCloseReason` is set (none is); the fixture's line cites become symbol cites | 0 |
| C2 | Pin in-batch pts/qts order, own-presence-only `processEvents` (+control), qts ack = one `messages.receivedQueue` | +5 |
| C3 | Pin the five untested `requestChannelPoll` sites and the explicit-poll dedup (G1); the pinned-topics site with `chats` (B5 pins it without) | +6 |
| C4 | Pin G2 edge cases (overlapping container, `seq_start` 0) as holes | +2 |
| C5 | Pin Q4 event order under a barrier; Q9 two polls during a pending channel reset replay it once | +2 |
| C6 | `StoryUpdateEventTests` names the lost push | 0 (one test changed) |
| C7 | Monoforum history fill: reply target and `getSavedDialogsByID` before storing | +1 |
| C8 | Confirmation channel deletion vs plain delete: thread stats and ephemeral replacement | +2 |
| C9 | `ScriptedServer.onWorker` / `workerRequestPayloads`; the preload (`.download`) fill confirms through its session | +1 |

### E1: docs

`followups.md`, `docs/state-sync-audit-2026-10.md` (Q15, :279, :291, :295) and CLAUDE.md, with `<sha-XN>` placeholders
the executor fills from the plan's commits. 0 tests.

## Items found already done

- Logging laziness: `Logger.log` already takes an `@autoclosure` and returns early when off (`Log.swift:284-290`);
  only the two eager `String(format:)` durations remained (D5).
- C2 `channels.getMessages` payload: `ChannelSyncCharacterizationTests.testViewPollStoresFetchedReplyTarget`
  (+ the standalone-poll, channel-reset and synchronous-reset variants).
- Q12 "barrier after the FIRST push": moot since b7fde4f7b8 (no push involved); covered by
  `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and
  `testUpdateForChannelWithoutStateInDifferenceResetsChannel`.
- Flow 3 dropped events: `DifferenceCharacterizationTests.testDifferenceTooLongAfterASliceDeliversTheSliceEvents`.
- G1 sites already tested: `testUpdateForChannelWithoutStatePollsChannelDifference`,
  `testDeleteForChannelWithoutStatePollsChannelDifference`.
- The three dead-code items are still dead at HEAD (grep: self-references only).

E1 records the first four in `followups.md` as already done or moot.

## Composition result

Scratch: `/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fu-plan/revise/`
(`stage.sh`, `parse_all.sh`, `counts.py`, the `build_*.py` that wrote the revised JSON from the pre-revision copies
in `orig/`, and the `pages_*.py` that wrote the pages).

- Touched trees: `submodules/TelegramCore`, `submodules/Postbox`, and for E1
  `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, `docs/state-sync-audit-2026-10.md` and
  `CLAUDE.md`. All were copied fresh from the worktree to `revise/final/`, and all 24 tasks were applied in plan order
  (D1-D5, A1-A4, B1-B5, C1-C9, E1), each `--check`, `--tests`, `--prod`. Every step succeeded (72 of 72).
- `xcrun swiftc -parse` passes on all 42 changed or new Swift files (20 production, 22 test); none imports UIKit,
  Display or AppKit.
- No two test classes share a name; the renamed filter has no caller left under its old name.
- Every page has the eight required sections and the exact `Co-Authored-By` trailer; every new file and every
  replacement's new lines in the JSON appear in its page (B3, B4, B5 and E1 carry a generated "Full code" section).

## Interfaces

| Interface | Defined by | Used by | Checked |
|---|---|---|---|
| `struct ConfirmedGhostTail { confirmation, versions }`, `confirmStoredMessagesAboveTopMessages(postbox:network:accountPeerId:fetchedChats:logPrefix:) -> Signal<ConfirmedGhostTail?, NoError>` | D4 (end of `StoredMessageConfirmation.swift`) | reset (`ResetState.swift`), chat-list fill (`Holes.swift`); B1 changes the rule it reads (`storedCloudMessagesAboveTopMessages`) | B1's anchors are inside that rule, not at the file end; both callers get B1's fix through D4's helper |
| `applyStoredMessageConfirmation(transaction:accountPeerId:mediaBox:confirmation:versions:)` | HEAD, signature unchanged | reset, chat-list fill, history fill (all pass `postbox.mediaBox` after D and A), C8 directly | B3's registry is keyed by that media box; all three apply sites still pass it |
| `StoredMessageConfirmationDeletionReporters.shared.register(mediaBox:report:) -> Disposable` (report: `([MessageId], Transaction) -> Void`), `.report(_:mediaBox:transaction:)`, `DeletedMessageId.init(receivedDeletionOf:)` | B3 | `AccountStateManager.init`/`deinit`; `applyStoredMessageConfirmation` | weak media box, `[weak self]` report, removed on deinit: no Postbox retention (C1-safe); naming matches the replay (`.global` for private chats/basic groups, `.messageId` otherwise) |
| `Transaction.afterCommit(_:)` (public, additive) | B3 (`Postbox.swift`: `Transaction`, `PostboxImpl.currentAfterCommitActions`, the end of `internalTransaction`) | `AccountStateManager.noteStoredMessageConfirmationDeletions` | anchors untouched by A2/A4; one `Transaction` construction site, so one drain site |
| `Impl.notifyConfirmedDeletions(_:)` | B3 | the `afterCommit` action of `noteStoredMessageConfirmationDeletions` | via `impl.with` (async to the manager queue), after the commit |
| `Transaction.wasMessageDeletedRecently(_:) -> Bool`, `Transaction.recentlyDeletedMessagesLifetime` (public, additive) | A2 | `fetchedMessagesWithoutRecentDeletions`, `FetchedAnswerAge.defaultMaximum` | history fills (A2) and the reset and the chat-list fill (B4) |
| `fetchedMessagesWithoutRecentDeletions(transaction:messages:logTag:logPrefix:)`, `enum FetchedAnswerAge { defaultMaximum, maximum, now(), isTooOldToStore(answeredAt:) }` | A2 (`HistoryFillReconciliation.swift`) | `fetchMessageHistoryHole` (answer, follow-up), B4 (`ResetState.swift`, `fetchChatListHole`); tests set `maximum` | `maximum` restored by a teardown block in every test that sets it (A2: 1, B4: 2) |
| Record inputs: `MessageHistoryTable.removeMessages` (every requested id), `removeMessagesInRange` (range), `Transaction.deleteMessagesWithGlobalIds` (global ids) | A2 | every confirmation deletion (D4/B1 reset and chat-list fill, history fills) goes through these | consistent: a confirmed deletion is not brought back by any fill within the bound |
| `historyFillRequestRetryingTransientErrors(_:describe:) -> Signal<T?, NoError>`, `historyFillRequestErrorIsDefinite(_:)` | A1 | the fill's own request in `fetchMessageHistoryHole` (all sources, so C7's monoforum and C9's `.download` fills too) | A2's `answeredAt` is taken after it, so A1's retries do not age the answer |
| `AccumulatedPeers.unionKeepingFullCopies(with:)` (+ private `keepFullUsers`, `keepFullChats`) | A3 | the fill's `store` merge only; `union(with:)` unchanged | min flags: user flags.20, channel/community flags.12 (schema checked) |
| `Transaction.getHole(containing:)` (filtered) | A4 | `StateReplay.swift:738` (`.groupCreated`, `.channelMigratedFromGroup`), test helper `historyFillHoleSpaces` (`HistoryFillTagReconciliationTests:39`) | that test still holds: the `.everywhere` hole 1...max contains id 7 |
| `Api.Update.peerIds` (`updatePinnedForumTopics` case) | B5 | `SyncSnapshot.swift` peer loading, and `verifyTransaction` through `AccountInitialState.peerIds` (missed at planning; Revision 9 moved the case to the load-only `loadOnlyPeerIds`) | C3's with-chats pin unchanged; `testPinnedForumTopicsForBotUserInDifferenceDoesNotResetIt` unaffected |
| `setNeedsHoleFromPreviousState(peerId:namespace:)` | D2 | `ChannelPolling.swift` (2), `SyncResolve.swift` (1) | no local became unused (`channelStates`, `pts` still read) |
| `Impl.accountResetDisposable` | B2 | the differenceTooLong reset in `pollDifference` | `reset()` does not dispose it; B4's restart runs inside the same subscription, so it is cancelled too |
| `StateSyncTestCase.retainedPostboxAtCloseReason` | C1 | no task sets it | every new test answers or releases what it holds (A2: 5 holds/5 releases, B4: 6/6, C5: 2/2) |
| `ScriptedServer.onWorker(_:_:)`, `workerRequestPayloads` | C9 | C9 | worker answers never enter held/release |
| History-fill test helpers (`HistoryFillApi`, `storeHistoryFillMessages`, `addHistoryFillHole`, `historyFill`, `runHistoryFill`, `downwardFillDirection`, `historyFillHoleSpaces`) | HEAD, internal in `HistoryFillReconciliationTests.swift` | A1, A2, A3, B3, C9 | no task renames them |

## Counts

Starting point (HEAD 2ffe3d39aa, counted as `func test…()` in the composed trees): TelegramCoreTests 441,
PostboxTests 193. Counted again on the fully composed trees: 485 and 207; A4's revision at execution added 2 Postbox tests, so 485 and 209; the G-A fix round (after B5, Revision 8) added 4 TelegramCore tests, so 489 and 209; the G-B fix round (after the G-A one, Revision 9) added 4 more, so 493 and 209.

| After | +TelegramCore | +Postbox | TelegramCoreTests | PostboxTests |
|---|---|---|---|---|
| HEAD | | | 441 | 193 |
| D1-D5 | 0 | 0 | 441 | 193 |
| A1 | 5 | 0 | 446 | 193 |
| A2 | 5 | 11 | 451 | 204 |
| A3 | 2 | 0 | 453 | 204 |
| A4 | 0 | 4 | 453 | 208 |
| B1 | 3 | 0 | 456 | 208 |
| B2 | 1 | 0 | 457 | 208 |
| B3 | 4 | 1 | 461 | 209 |
| B4 | 4 | 0 | 465 | 209 |
| B5 | 1 | 0 | 466 | 209 |
| G-A fix | 4 | 0 | 470 | 209 |
| G-B fix | 4 | 0 | 474 | 209 |
| C1 | 0 | 0 | 474 | 209 |
| C2 | 5 | 0 | 479 | 209 |
| C3 | 6 | 0 | 485 | 209 |
| C4 | 2 | 0 | 487 | 209 |
| C5 | 2 | 0 | 489 | 209 |
| C6 | 0 | 0 | 489 | 209 |
| C7 | 1 | 0 | 490 | 209 |
| C8 | 2 | 0 | 492 | 209 |
| C9 | 1 | 0 | 493 | 209 |
| E1 | 0 | 0 | 493 | 209 |

PostboxTests are not in the default suite: run `Make.py test --target //submodules/Postbox:PostboxTests` after A2,
A4 and B3. A1's and A2's tests are compile-RED (they name new symbols: A2's TelegramCore file names
`FetchedAnswerAge`), and so is B3's Postbox test (`afterCommit`); every other new RED test is assert-RED, as its page
lists.

## Rule checks on the composed result

- **Swift 6.4 miscompile shape**: the composed diff adds two `[weak …]` captures, both in escaping closures passed
  directly (`register(mediaBox:report: { [weak self] … })`, `ActionDisposable { [weak self] … }`). No local `let`
  closure with a capture list is added; `startReferencedDataFollowUp` is a local function that, like
  `storeAndCloseHole`, captures `storeMessages`, a `var`, which is harmless with no weak or unowned capture list, and
  the B3 Postbox test's log is a class, not a captured `var`.
- **UIKit / Display / AppKit**: none imported by any changed or new file.
- **Postbox import guard (CLAUDE.md rule 12)**: every touched Swift file is under `submodules/Postbox/` or
  `submodules/TelegramCore/`, which `PostboxImportCheck.py` exempts (`EXEMPT_PREFIXES`); no allow-list change.
- **Public API**: Postbox gains `Transaction.wasMessageDeletedRecently(_:)`, `Transaction.recentlyDeletedMessagesLifetime`
  (A2) and `Transaction.afterCommit(_:)` (B3), all additive; Telegram-Mac shares Postbox and gains them unused.
  `Transaction.getHole(containing:)` changes its answer in place (A4; Telegram-Mac callers to check at merge). No
  encoding changes; no availability-gated API.
- **Queue rules**: B3's report runs on the Postbox queue inside the transaction; the pipe's hop to the manager queue
  (`impl.with`, async) runs from an `afterCommit` action. `MessagesRemovedContext` is lock-protected, as the replay
  already relies on.
- **Give-up paths**:
  - A1's definite answer → nil is the one path that stops, and it is owner-sanctioned (D4). It is not new: before
    A1 every error ended the same way. `ManagedMessageHistoryHoles` marks the entry completed, suppresses it for 20 s
    and starts it again while the view still shows the hole, so a persistent 4xx (or, since the G-A fix round, a
    `TL_` failure to read the answer) stays a 20-s loop, as before A1.
  - A2's stale answer → nil takes the same path (the hole manager fetches again after 20 s; `SparseMessageList` drops
    that subrange from its list instance, and the Postbox hole stays for the chat view to refill). The follow-up, the
    reset and the chat-list fill restart themselves on a stale answer; B2 still cancels a reset when its manager goes.
  - A1's transient path never ends: the hole manager's entry stays pending until the request succeeds, for the
    session (the hole manager never drops a pending fill; it is disposed only at teardown).
  - A2's capacity drops fall back to the pre-D2 behaviour for the dropped entries; nothing gives up.

## Cross-task interplay

- **Confirmation deletions feed the record (A2 × D4/B1/B3)**: the reset's and the chat-list fill's ghost-tail
  deletions and every history fill's candidate deletions go through `deleteMessagesWithGlobalIds` /
  `_internal_deleteMessages`, so they enter the record and no fill (B4: no reset or chat-list fill either) brings
  them back while the record holds them; B3 fires their events, the pipe after the commit.
- **The record's lifetime bounds the answer-to-store wait (A2 × A1 × B4)**: resolved by `FetchedAnswerAge` (Revision 2).
  The bound is 270 s against the record's 300 s; the margin covers the answer's flight (history fill) and nothing is
  needed for the reset and the chat-list fill, which time themselves from their first request's send.
- **A1 × ManagedMessageHistoryHoles**: a fill stuck on transient errors keeps its key pending, so the hole manager
  starts no other fill for that chat/thread/space until it succeeds or the manager goes (its `deinit` disposes the
  pending fills, G-A fix round). The view shows the hole as loading meanwhile.
- **A2 × fill results**: `FetchMessageHistoryHoleResult.ids` (`fullIds`) is computed from the unfiltered answer, so
  it still lists skipped ids. `SparseMessageList` maps `result.ids` through `transaction.getMessage` with
  `compactMap`, so a skipped id drops out; harmless as far as traced, not pinned.
- **A4 × StateReplay**: `.groupCreated` / `.channelMigratedFromGroup` read `getHole(containing: id - 1)` and remove
  1...id from each space returned. The `.everywhere` hole left below the group's first message ends exactly at
  `id - 1`, which the index alone never answered; with A4 the trim fires there and removes it (intended). A tag-space
  hole that starts exactly at the group's first message is no longer trimmed by one id (A4's page).
- **B1 × D4**: B1's wider rule (archived dialogs) reaches both callers through D4's single helper.
- **B4 × B1 × D4**: B4 anchors on D4's text in `ResetState.swift` and `fetchChatListHole`, which B1 and B3 do not
  touch; the ghost tail is still computed against the fetched top id and applied after both (filtered) stores.
- **B4 × B2**: the reset's restart is part of the same signal, so `accountResetDisposable` cancels it.
- **B2 × C1**: B2's test drops its own manager; with the fix, the waiting reset is disposed, so the Postbox is
  released; before the fix the reset runs to completion and then releases, so C1 does not mask the RED.
- **B3 × C1 / C8**: the registry holds a weak media box and a `[weak self]` closure, so it retains nothing; an
  `afterCommit` action holds the manager's `impl` only until it runs. C8 calls `applyStoredMessageConfirmation`
  directly and asserts storage only, so an event fired for a registered manager does not disturb it.
- **B5 × C3**: B5 first; C3's with-chats pin passes before and after.
- **A1 × C1**: a fill still waiting to retry a transient error at tearDown would keep the Postbox past `close()` and
  fail C1's check; no new test ends in that state.

## Remaining problems (not mechanical; for the owner or the implementer)

1. **Verification is parse-only**: no type-check, build or test run was done (per the brief). The first build is the
   type-check; each page names a grep that catches a missed call site first.
2. **Other stores of top messages** do not consult the record: `ManagedSynchronizePinnedChatsOperations` (two
   `.UpperHistoryBlock` stores after the pinned-dialogs round trip) and `ChatListFiltering` (a folder's chats). The
   ruling named the reset and the chat-list fill only; the same two lines would cover them.
3. **A3 extends D3 to channels and communities** by decision (Revision 6). A newer min copy's data (title, photo,
   username) is dropped in favour of an older full copy until the next full update; D3 accepts that for users.
4. **A1's retry ignores `FLOOD_WAIT_n` seconds** and caps at 5 s; with `automaticFloodWait` the engine waits flood
   waits out itself, so one is rarely handed back. A permanently transient error (e.g. a deterministic 500 for one
   chat) keeps that fill retrying every 5 s for the session (the hole manager never drops a pending fill; it is
   disposed only at teardown) (D4 as written).
5. **B3**: `messagesRemovedContext` is never pruned, and now also grows by every confirmed-deleted id, uncapped ghost
   tails included.
6. **A4 changes a public Postbox method's answer in place.** Telegram-Mac shares Postbox and its callers could not be
   grepped here; the owner should check that client (A4's Risks say so).
7. **C1 may fail existing tests on its first run** if any of them leaks its Postbox (candidates: B2's self-built
   manager, `HistoryFillReconciliationTests.testCancelledFillWritesNothing`, `PollResultLossCharacterizationTests`).
   Treat such a failure as a leak to fix, not as a reason to set `retainedPostboxAtCloseReason`.
8. **Not forced by any test**: the Q13-extension (`standalonePollDifference`) needs a production hook; Q9's exact
   double-replay interleaving; the private-chat confirmation arm leaves an anchor's ephemeral replacement stored
   (noted, not pinned).
9. **A2's risk**: a deletion that is not a server verdict, followed within the bound by a fill holding the message,
   closes the hole without it (a permanent local gap until a reset). No such path exists in TelegramCore today
   (checked: interactive deletes and clears are queued to the server; `replacePendingWalletTransferMessage` deletes
   a server id and then moves the local message onto it, so the message exists). A new path needs care. B4 widens
   the consequence to a chat-list preview (the top message stays out until the chat's next history fill).
10. **The reset test deletes interactively, not by a push** (B4): a pushed update cannot land during a reset, which
    runs inside the poll cycle; the chat-list fill test uses a pushed `updateDeleteMessages`.
11. **The bound's timing is conservative for the reset, the chat-list fill and the follow-up** (timed from the first
    request's send): an attempt whose own requests took longer than 270 s is redone once. A history fill times
    itself from its answer and relies on the 30-s margin for the answer's flight.

## Review Focus

The failure modes most likely to reach users that no task's tests exercise:

1. **A refetch loop under a long incident (A2 × B4 × A1).** Every fill, reset or chat-list fill whose wait passes
   270 s writes nothing and fetches again. With a confirmation that keeps failing transiently for longer than that,
   each attempt is discarded and redone; the tests shorten the bound to 0.2 s and pass on the second attempt. Watch
   for holes that stay "loading" through an incident, and for a reset that repeats getDialogs. Since the G-B fix
   round (Revision 9) a stale reset or chat-list fill keeps its ghost-tail confirmation and waits 1 s, doubling to
   60 s, before each restart in a row, so one slowed by its confirmation converges; the history fills are unchanged.
2. **A1 under a sustained server incident.** Every fill that meets a 5xx stays pending and retries every 5 s: all
   open views' holes, the preload manager's fills for many chats, `SparseMessageList`'s media tabs. Before, each
   failed once and the hole manager retried after 20 s. A hole manager's fill retries for the session (the hole
   manager never drops a pending fill; it is disposed only at teardown), so the number of retrying fills grows with
   every chat opened during the incident until it ends. The tests cover one fill and two errors, and the teardown.
3. **A hole closed over a message the server still has (A2), now also a chat-list preview (B4).** A fill skips any
   answer message on the record and still closes its range; the reset and the chat-list fill skip a top message on
   it. Today's recorded deletions are server verdicts, but the record also matches by global id (any private chat or
   basic group) and by range, and every requested id is recorded whether or not it was stored.
4. **D1's events at scale (B3 × B1).** A confirmation deletion marks its ids "deleted interactively", which
   `ChatHistoryListNode` turns into its delete animation in an open chat. A top-0 chat (history cleared on another
   device, now including archived dialogs via B1) has its whole stored history confirmed, uncapped, and deleted in one
   transaction: if that chat is open, hundreds or thousands of bubbles animate at once, and the ids stay in
   `messagesRemovedContext` for the session. The tests delete one or two messages.
5. **A chat that vanishes from the list (B4).** A user chat whose only stored message was a top message deleted during
   the reset or the chat-list fill leaves the list until its next message, as after a received deletion of that
   message; no test covers a chat with nothing else stored.
