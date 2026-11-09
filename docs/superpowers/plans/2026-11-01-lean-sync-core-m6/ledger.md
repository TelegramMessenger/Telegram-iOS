# M6 ledger

Owner, 2026-11-01: "Proceed to M6"; the plan's decisions 0-5 approved as written, "and O-6 and R-6 on both paths too" (decision 0: R-1 to R-6 and O-1 to O-6 on both paths).

## Part 0: the read-state defects (decision 0)

RED runs are on `TelegramCoreTests` with the fix's sources taken back to `HEAD` (the new test kept); GREEN runs on
`TelegramCoreTests` and `TelegramCoreTestsLeanSyncCore`, class `ReadStateFixesTests`.

### R-1: a failed push is asked again with the backoff

- `pushPeerReadState`: `readHistory`, `channels.readHistory` and `markDialogUnread` go through
  `readStateRequestRetryingTransientErrors` (new, `State/ReadStateRequestRetry.swift`): a transient error is asked again
  after `readStateRetryDelay` (200 ms per failure, at most 5 s, the shape of `forumTopicListRetryDelay`); a definite
  answer (`historyFillRequestErrorIsDefinite`, the classifier the history fills and `syncCoreHistoryFailure` use) ends
  the push, logged with the code and text. The verify step adds `pushedReadStateCoversLocalMark` to the equal count:
  the local incoming mark at or below the pushed one, the same unread mark; otherwise `.retry`, so the operation runs
  again with the newer mark. Secret chats unchanged.
- Tests: `testAFailedPushIsAskedAgainWithTheBackoff` (500, then success: two `readHistory`, the slot confirmed),
  `testADefinitelyRejectedPushEnds` (400 PEER_ID_INVALID: one request, confirmed; passes before too, pins the end),
  `testAPushIsNotConfirmedWhenTheLocalMarkMovedPastIt` (a read over an outgoing message while the push is held).
- RED: `XCTAssertEqual failed: ("1") is not equal to ("2") - the failed push was not asked again: ["updates.getDifference",
  "messages.readHistory"]`; `XCTAssertEqual failed: ("Optional("completed")") is not equal to ("Optional("retry")")` and
  `the newer mark's push was confirmed unsent: nil`.
- GREEN: 3/3 on both targets.

### R-2 and R-3: a server read state behind the local mark keeps it, and its push (one commit: one helper)

- `State/ServerReadStateWrite.swift` (new): `readStateKeepingLocalMark` (the local incoming mark, count and unread mark
  over the server's outgoing mark and top, when `localReadMarkIsAheadOfServer`) and
  `resetIncomingReadStatesKeepingLocalMarks`, which stores the states and queues a push for every chat whose mark it
  kept, keeping a queued push's `thenSync` and a queued validation after the push (Postbox gains
  `Transaction.getIncomingReadStateSynchronizationOperation` and `setNeedsIncomingReadStatePush`; the table reads one
  peer's operation, its uncommitted change included).
- Used at: the replay's `.ResetReadState` (it queued a validation, then the reset cleared it: R-2) and
  `.ResetIncomingReadState` with a matching pts (it kept the mark by `max` but wrote the server's count and cleared the
  push; now the local count and the push); the account reset (`ResetState.swift`), the chat-list page
  (`writeFetchedChatListPage`, both paths), the pinned sync, chat filters' dialogs, the view tracker's channel opened
  outside the chat list (its state has nothing unread, so it never keeps a mark: the helper only for uniformity) (R-3);
  and validation, which returned `.retry` and found the server behind again at once: it now keeps the mark and queues
  the push (`keepingValidation: false`, so a push the server rejects does not loop through validation).
- Not changed: secret chats' `resetIncomingReadStates` (index-based, the client is the authority).
- Tests: `testAReplayedReadStateBehindTheLocalMarkKeepsItsPush`, `testAReplayedInboxReadBehindTheLocalMarkKeepsItsPush`
  (replayed through `FinalStateReplayer.applyReplay`), `testAChatListPageBehindTheLocalMarkKeepsItAndItsPush`
  (`fetchChatListHole`), `testValidationThatFindsTheServerBehindPushes`.
- RED: `the local mark's push was not kept: nil` (both replays); `XCTAssertEqual failed: ("2") is not equal to ("0")`
  (the inbox read wrote the server's count); `("1") is not equal to ("3") - the local mark was overwritten` (the page);
  `("Optional("retry")") is not equal to ("Optional("completed")")` (validation).
- GREEN: 7/7 on `TelegramCoreTests`; on `TelegramCoreTestsLeanSyncCore` 44/44 with `NonMemberChannelReplayTests`,
  `NonMemberChannelReadStateTests`, `ResetCharacterizationTests`, `ChatListHoleFillTests`, `FinalStateReplayerTests`.

### R-4: the manager's retries back off

- `SynchronizePeerReadStatesContextImpl`: a failed operation (validation's `.retry`, the verify step's `.retry`, a peer
  that cannot be named) keeps the chat busy for `readStateRetryDelay(failures:)` (200 ms per failure in a row, at most
  5 s; the counter resets when an operation of the chat completes), then runs what the table holds; a newer operation
  arriving meanwhile waits as pending, as it does behind a running one.
- Test: `testTheManagersRetriesBackOff` (the manager over a validation whose `getPeerDialogs` leaves the chat out:
  between 2 and 6 rounds in 1.5 s).
- RED: `XCTAssertLessThanOrEqual failed: ("12695") is greater than ("6") - the operation ran again without backing off:
  12695 rounds in 1.5 s`.
- GREEN: `TelegramCoreTests` 45/45 (with the five neighbouring classes of R-2/R-3), `TelegramCoreTestsLeanSyncCore` 8/8.

### R-5: validation backs off, ends on a definite answer, ends for a missing peer

- `dialogTopMessage`'s `getHistory` and `dialogReadState`'s `getPeerDialogs` go through
  `readStateRequestRetryingTransientErrors`: a transient error is asked again with the backoff (a `getHistory` error
  confirmed the operation as "no dialog"; `getPeerDialogs` used `retryRequest`, which asked a definite answer again for
  ever); a definite answer ends the validation (confirmed), logged. `inputPeer` and `inputSecretChat` read the stored
  peer in a transaction (`storedPeer`) instead of `loadedPeerWithId`, which never emits for a peer that is not stored:
  such a peer ends the operation, logged (validation confirms, a push sends nothing and the verify step confirms). A
  stored peer that cannot be named still asks to be run again (now with R-4's backoff).
- `docs/state-sync.md` invariant 12 drops the read-state validation from its open exceptions; a comment in
  `NonMemberChannelReadState.swift` follows R-2's validation change (it said validation would retry a higher mark
  without end; it now pushes it).
- Tests: `testValidationAsksAFailedGetHistoryAgain` (500 then success: the dialog's mark applied),
  `testValidationEndsOnADefiniteGetPeerDialogsAnswer` (400 CHANNEL_PRIVATE), `testAnOperationForAPeerThatIsNotStoredEnds`.
- RED: `("1") is not equal to ("2") - the failed getHistory was not asked again`, `("0") is not equal to ("3") - the
  server's read state was not applied`; `("nil") is not equal to ("Optional("completed")") - the validation did not end:
  [..., "messages.getPeerDialogs", "messages.getPeerDialogs"]`; `the operation waited for the peer` (3 s, nothing).
- GREEN: `TelegramCoreTests` 37/37 (with `NonMemberChannelReplayTests`, `NonMemberChannelReadStateTests`),
  `TelegramCoreTestsLeanSyncCore` 11/11.

### R-6: thread, topic and saved-dialog reads are kept and pushed until the server has them

- Design: a preferences entry, `PreferencesKeys.pendingThreadReads` (54), as `pendingForumThreadInfos` does, not an
  operation-log tag: the set is small, keep-highest per (peer, thread) is one list of `{peerId, threadId, maxId}`, and
  Postbox's read-state table has one slot per peer and no thread. `addPendingThreadRead` writes it in the transaction
  that moves the local mark (`_internal_toggleForumThreadUnreadMarkInteractively`'s read,
  `_internal_markForumThreadAsReadInteractively`, `_internal_togglePeerUnreadMarkInteractively`'s topics,
  `ReplyThreadHistoryContextImpl.applyMaxReadIndex`), in place of the fire-and-forget request. `managedThreadReadPushes`
  (`State/PendingThreadReads.swift`), started in `AccountTaskManager` beside `managedSynchronizePeerReadStates` (app
  only), keeps one push per thread (replaced when the queued mark moves): `readSavedHistory` for a monoforum (the thread
  is the sub-peer), `readDiscussion` otherwise, through `readStateRequestRetryingTransientErrors`; then it drops the
  item if its mark is at or below the one sent. A definite answer, or a chat or sub-peer that is not stored or cannot be
  named, drops it, logged. The comment thread's revalidation (`getDiscussionMessage`) followed the read request; it now
  waits until the thread's queued read has gone (`pendingThreadReadPushed`). Not changed: a monoforum thread's
  `markDialogUnread` (a mark-unread, not a read) is still sent once.
- Small behaviour differences: a monoforum read whose sub-peer cannot be named was sent as `readDiscussion`; it is now
  dropped, logged. The read leaves on the push loop's queue, not inside the transaction.
- Tests: `testAFailedThreadReadIsAskedAgain` (500, then true: two requests, the queue empty),
  `testADefinitelyRejectedThreadReadIsDropped` (400 MSG_ID_INVALID), `testThreadReadsKeepTheHighestMark` (10 under 20
  kept out; 30 while 20 is in flight replaces it: three requests, the last with 30, the queue empty).
- RED: the pre-fix code has no queue to test, so the RED run keeps the queue and replaces the push's retry with the
  pre-fix send (one attempt, the error swallowed, as the four sites did): `XCTAssertEqual failed: ("1") is not equal to
  ("2") - the failed read was not asked again: ["updates.getDifference", "messages.readDiscussion"]`; the other two pass
  under it (they pin the queue, which did not exist).
- GREEN: `TelegramCoreTests` 15/15 (with `ForumThreadInfoRetryTests`), `TelegramCoreTestsLeanSyncCore` 14/14.

## Part 0: the outbox defects (decision 0)

RED runs are on `TelegramCoreTests` with the fix's sources taken back to the commit before it (the new test kept);
GREEN runs on `TelegramCoreTests` and `TelegramCoreTestsLeanSyncCore`, class `OutboxFixesTests`.

### O-1: the reactions and poll-votes adders replace only the same thread's entry

- `addSynchronizeMarkAllUnseenReactionsOperation` and `addSynchronizeMarkAllUnseenPollVotesOperation` share
  `addSynchronizeMarkAllUnseenThreadOperation`: it enumerates the chat's entries of the tag, keeps out a mark at or below
  the same thread's queued one, and otherwise removes only the same thread's entries before adding the new one. Both
  looked at the chat's oldest entry alone and removed it whatever its thread. The mentions' adder (no thread) unchanged.
- Tests: `testReactionsMarkAllReadKeepsAnotherThreadsEntry`, `testPollVotesMarkAllReadKeepsAnotherThreadsEntry`.
- RED: `XCTAssertEqual failed: ("["2:20"]") is not equal to ("["1:10", "2:20"]") - another thread's mark-read was lost`,
  `("["2:5"]") is not equal to ("["2:20", "1:15"]")` (a lower mark of thread 2 replaced thread 1's entry);
  `("["7:20"]") is not equal to ("["nil:10", "7:20"]")` (poll votes).
- GREEN: 2/2 on both targets.

### O-2: the pinned saved-chats loop backs off instead of hanging

- `ReadStateRequestRetry.swift` generalizes R-1's retry: `requestRetryingTransientErrors(_:logTag:describe:)` (a
  transient error asked again after `readStateRetryDelay`; a definite answer, `historyFillRequestErrorIsDefinite`,
  logged and passed on as the error) and `requestRetryingTransientErrorsEndingOnDefiniteAnswer` (the definite answer
  becomes nil); `readStateRequestRetryingTransientErrors` is the latter with the log tag `SynchronizePeerReadStates`,
  its log lines unchanged.
- `synchronizePinnedSavedChats`: `messages.getPinnedSavedDialogs` through the latter; a definite answer completes the
  operation (it returned `.never()` on any error, so the entry stayed and the loop for the tag hung). Success unchanged
  (nothing is merged).
- Tests: `testPinnedSavedChatsAskAFailedRequestAgain` (500, then not-modified: two requests, the queue empty),
  `testPinnedSavedChatsEndOnADefiniteAnswer` (400 PEER_ID_INVALID: one request, the queue empty).
- RED: `failed - condition not met in 15.0 s` (both: the entry stayed) and `XCTAssertEqual failed: ("1") is not equal to
  ("2") - the failed request was not asked again: ["updates.getDifference", "messages.getPinnedSavedDialogs"]`.
- GREEN: 4/4 on both targets; `ReadStateFixesTests` 14/14 on `TelegramCoreTests` (the generalized helper).

### O-3: the viewed-stories and peer-stories loops start an entry only if it is not running

- `ManagedSynchronizeViewStoriesOperationsHelper` and `ManagedSynchronizePeerStoriesOperationsHelper` keep
  `(mergedIndex, disposable)` per peer and begin an entry only when the peer has no run or its run is another entry
  (then the old run is disposed). `replace` was initialised to true and never set false, so each emission of the
  operation-log view began every entry again and overwrote the stored disposable without disposing it. Keyed by the
  merged index rather than the viewed story's id, so a re-added entry with the same story id still runs.
- Tests: `testViewedStoriesStartARunningEntryOnlyOnce` (two peers' held `stories.readStories`: two requests; a higher
  story of the first peer: one more), `testPeerStoriesStartARunningEntryOnlyOnce` (`stories.getPeerStories`).
- RED: `XCTAssertFalse failed - a running entry was started again: ["updates.getDifference", "stories.readStories",
  "stories.readStories", "stories.readStories"]` (and one more after the higher story), the same for
  `stories.getPeerStories`; both also `the Postbox was still retained 5 s after close()` (the overwritten runs were never
  disposed).
- GREEN: 6/6 on both targets.

### O-4: chat-list filters move their stored base only with the calls that succeeded

- `synchronizeChatListFilters` (`.sync`, the three-way path): each deletion, update, the reorder and the tags toggle
  records its success (`afterCompleted`); the final transaction stores `state.filters = mergedFilters` as before and
  `state.remoteFilters = chatListFiltersKnownToServer(...)`: the merged result when every call was answered (unchanged),
  otherwise the server's list with the answered deletions removed, the answered updates applied, the answered additions
  appended, and the merged order only if the reorder was answered. `remoteDisplayTags` takes the local setting only when
  the toggle was answered (or not needed), else the server's. The quick path (local equal to the base) is unchanged.
- Retried by the next sync (a local change, the next launch), not at once; O-6 adds the transient retry of each call.
- Tests: `testAFailedFolderUpdateIsSentAgainByTheNextSync` (400 FILTER_INCLUDE_EMPTY on `messages.updateDialogFilter`:
  the base stays empty; the next sync sends the folder again and then stores it),
  `testAFailedTagsToggleKeepsTheStoredBase` (403 on `messages.toggleDialogFilterTags`).
- RED: `XCTAssertEqual failed: ("Optional([...filter(id: 2...)])") is not equal to ("Optional([])") - the refused folder
  moved the stored base`, `XCTAssertTrue failed - the refused change was not sent again: [..., "messages.updateDialogFilter",
  "messages.updateDialogFiltersOrder", "messages.getDialogFilters"]`; `("Optional(true)") is not equal to
  ("Optional(false)") - the refused toggle moved the stored base`.
- GREEN: 8/8 on both targets.

### O-5: a failed sticker-pack fetch keeps the stored items

- `fetchStickerPack` returns `(info, [ItemCollectionItem]?)`, nil items on an error (logged with the pack id and the
  error) instead of `(info, [])`; the locally added packs' fetch skips a nil pack (no info or item write) and
  `resolveStickerPacks` leaves it out of the items to replace, so the final transaction keeps its stored items. Not
  changed: the info written for that pack is still the server's (so its hash), which means a pack refused once keeps its
  old items until its hash changes; with O-6 only a definite answer gets here.
- Test: `testAFailedStickerPackFetchKeepsTheStoredItems` (a pack added locally after the operation recorded the empty
  list; 400 STICKERSET_INVALID on `messages.getStickerSet`; `getAllStickers` not modified).
- RED: `XCTAssertEqual failed: ("Optional(0)") is not equal to ("Optional(1)") - the failed fetch wrote an empty item
  list over the pack: ["updates.getDifference", "messages.getStickerSet", "messages.getAllStickers",
  "messages.reorderStickerSets"]`.
- GREEN: 9/9 on both targets.

### O-6 (1/4): the chat and message loops retry a transient error

- Every request of these loops goes through `requestRetryingTransientErrors(_:logTag:describe:)` (O-2's helper): a
  transient error is asked again in place with the backoff; a definite answer is logged and reaches the loop's existing
  error handling, which drops the entry as before. Loops: consume contents (`messages.readMessageContents`,
  `channels.readMessageContents`), mark-all mentions (`getUnreadMentions` and both `readMessageContents`), reactions
  (`readReactions`), poll votes (`readPollVotes`), the pending consume and reaction-read actions (both
  `readMessageContents`; their tag-summary validations unchanged), cloud deletions, clears and leaves (all 19 requests:
  scheduled, quick-reply and channel deletions, `deleteMessages`, `deleteChannel` then `leaveChannel` on a definite
  answer, `deleteChat`, `deleteChatUser`, `reportSpam`, `deleteHistory`, `deleteSavedHistory`, `deleteTopicHistory`,
  `deleteQuickReplyShortcut`, `channels.deleteHistory`), drafts (`saveDraft`), grouped peers (`folders.editPeerFolders`),
  viewed stories (`stories.readStories`). Requests inside a `restart` loop (`readReactions`, `deleteHistory`, ...) retry
  inside the round.
- Left as today (the owner's note): a pending consume or reaction-read action still marks the message consumed locally
  when its request is definitely refused.
- Tests: one `test…AskATransientErrorAgain` per loop (500, then success: two requests, the entry or pending action
  gone): consume contents, mark-all mentions, reactions, poll votes, consume actions, reaction-read actions, cloud
  deletion, drafts, grouped peers, viewed stories; `testCloudMessageDeletionDropsADefinitelyRejectedEntry` (400: one
  request, dropped; passes before too, pins the end).
- RED: all ten `XCTAssertTrue failed - the failed request was not asked again: ["updates.getDifference",
  "<the request>"]` and `XCTAssertEqual failed: ("1") is not equal to ("2")`.
- GREEN: 20/20 on both targets.

### O-6 (2/4): pins and folders

- Pinned chats: `messages.getPinnedDialogs` through `requestRetryingTransientErrorsEndingOnDefiniteAnswer` (it was
  `retryRequestIfNotFrozen`, which retried every error but FROZEN_METHOD_INVALID for ever; a definite answer, that one
  included, now completes the operation, logged); `messages.reorderPinnedDialogs` through `requestRetryingTransientErrors`.
- Chat folders: `requestChatListFilters` (the sync's only caller) wraps `messages.getDialogFilters`;
  `_internal_requestUpdateChatListFilter` gains `retryingTransientErrors: Bool = false`, true from the sync's deletions
  and updates only (the interactive `TelegramEnginePeers` call unchanged); `updateDialogFiltersOrder` and
  `toggleDialogFilterTags` wrapped. A definite answer keeps O-4's base rule. The missing-peer resolution inside
  `requestChatListFilters` (`users.getUsers`, `channels.getChannels`, `getPeerDialogs`) is unchanged.
- Tests: `testPinnedChatsEndOnADefiniteAnswer` (400 FOLDER_ID_INVALID: one request, the entry gone),
  `testPinnedChatsReorderAsksATransientErrorAgain`, `testChatListFiltersFetchAsksATransientErrorAgain`,
  `testChatListFilterUpdateAsksATransientErrorAgain` (then the base holds the folder).
- RED: `failed - condition not met in 15.0 s`, `XCTAssertEqual failed: ("2") is not equal to ("1") - a definite answer
  was asked again: [..., "messages.getPinnedDialogs", "messages.getPinnedDialogs"]` (the second held unanswered); the
  other three `the failed request was not asked again` and `("1") is not equal to ("2")`.
- GREEN: 24/24 on both targets.

### O-6 (3/4): stickers and GIFs

- Installed packs (stickers, masks, emoji): the three `get…Stickers` requests through `requestRetryingTransientErrors`,
  then a definite answer becomes nil and ends the operation (`.frozen`, which already ended it; the request was
  `retryRequestIfNotFrozen`, retrying every other definite answer for ever); `getStickerSet` (a definite answer keeps the
  stored items, O-5), `installStickerSet` (both), `uninstallStickerSet`, `toggleStickerSets` (both) and
  `reorderStickerSets` through `requestRetryingTransientErrors`. Featured seen (`readFeaturedStickers`), saved stickers
  (`faveSticker`, both; FILEREF_INVALID / FILE_REFERENCE_ are 400, definite, and still go to revalidation), saved GIFs
  (`saveGif`, both), recent stickers (`saveRecentSticker`, both, `clearRecentStickers`) likewise.
- Not changed: the `.sync` pulls of saved stickers, GIFs and recents (`managedSavedStickers`, `managedRecentGifs`,
  `managedRecentStickers`), shared with callers outside the loops, keep `retryRequestIfNotFrozen` (they retry every error
  but FROZEN_METHOD_INVALID, so nothing is lost; a definite answer is asked again). An open question for M6b.
- Tests: `testInstalledStickerPacksEndOnADefiniteAnswer` (400 HASH_INVALID: one request, the entry gone),
  `testInstalledStickerPacksReorderAsksATransientErrorAgain`, `testFeaturedStickerPacksSeenAskATransientErrorAgain`,
  `testSavedStickerRemovalAsksATransientErrorAgain`, `testSavedGifRemovalAsksATransientErrorAgain`,
  `testRecentStickersClearAsksATransientErrorAgain` (the removals' queued pulls answered not-modified).
- RED: `failed - condition not met in 10.0 s` and `("2") is not equal to ("1") - a definite answer was asked again:
  [..., "messages.getAllStickers", "messages.getAllStickers"]`; the other five `the failed request was not asked again`
  and `("1") is not equal to ("2")`.
- GREEN: 30/30 on both targets.

### O-6 (4/4): the pull loops and the app log

- Peer stories: `_internal_pollPeerStories` gains `retryingTransientErrors: Bool = false`; the loop passes true, so
  `stories.getPeerStories` asks a transient error again and ends on a definite answer (as an error ended the poll
  before); every other caller polls once, unchanged.
- Localization: both `langpack.getDifference` requests through `requestRetryingTransientErrors`; a definite answer maps
  to `.done`, which ends the operation (logged by the helper). Behaviour change: any error mapped to `.reset`, which
  downloaded the whole localization (`_internal_downloadAndApplyLocalization`) and polled again; now a transient error
  asks the difference again and a definite one ends. A difference for another language still resets.
- Emoji keywords: `getEmojiKeywords` and `getEmojiKeywordsDifference` through
  `requestRetryingTransientErrorsEndingOnDefiniteAnswer` (they were `retryRequest`, which asked a definite answer, a bad
  language code, again for ever); nil completes the operation.
- App log: the send is `sendAppLogEvents(network:events:)` (extracted for the test), `help.saveAppLog` through
  `requestRetryingTransientErrors`; a definite answer drops the batch as any error did. The batch's deadline
  (`AppLogEventCollection.request`'s timeout) still bounds it.
- `docs/state-sync.md` invariant 12 lists the loops with the retried requests (FROZEN_METHOD_INVALID on getPinnedDialogs
  is no longer special: every definite answer ends it).
- Tests: `testEmojiKeywordsEndOnADefiniteAnswer` (400 LANG_CODE_INVALID), `testLocalizationUpdatesAskATransientErrorAgain`,
  `testPeerStoriesAskATransientErrorAgain`, `testAppLogEventsAskATransientErrorAgain` (calls `sendAppLogEvents`).
- RED: sources at the commit before, except `sendAppLogEvents` kept with its pre-fix body (one attempt, the error
  dropped), as R-6's RED did: `("2") is not equal to ("1") - a definite answer was asked again: [...,
  "messages.getEmojiKeywords", "messages.getEmojiKeywords"]`; `the failed request was not asked again:
  ["updates.getDifference", "langpack.getDifference", "langpack.getLanguage"]` (the full download); `[...,
  "stories.getPeerStories"]`; `("1") is not equal to ("2") - the failed batch was not sent again`.
- GREEN: 34/34 on both targets.

Part 0 gate (final-1101-1013, full sizes, GATE_BASE 3bbfb09d85 so PostboxTests ran): Lean, model diff 1000/1000, world runs ok; PostboxTests 248, 0 failures; truth core 300/300 and 100/100, old 300/300 and 100/100, no chunk failed; both suites 1079 tests, 0 failures; debug build; flips 1-200 failing=0 on both.

## M6a Task 1: the read-state machine

- `SyncCore/ReadState/{Boundary,Step,Host}.lean`, wired into `SyncCore.Sync` (`readState`); `#guard`s in
  `SyncCore/Tests/ReadStateTests.lean` (built by `SyncCoreLeanTests`; a temporary false `#guard` failed the build).
- Shape: a slot per `Key` (peer, thread option: chats, forum topics, comment threads and saved dialogs alike, R-6). The
  state is `wanted` (one `Want` per slot: key, mark, push or validation; newest change first), `running` (`Op`: token,
  the want it sends, failures, `request` or `committing`), `waiting` (backoffs: key, timer, failures) and `nextToken`.
  Inputs `changed key mark`, `validate key mark`, `dropped key`, `answered token answer`, `committed token result`,
  `timerFired token`; effects `send token key request`, `commit token plan`, `startTimer token ms`, `cancel token`.
- Rows: at most `limit` = 3 requests at once, the most recently changed ready want first, one per slot (L-4's shape);
  `pushed` and a validation's `state` at or above the mark the request sent commit guarded; a `state` below it puts a
  push of that mark back (R-2: a validation that finds the server behind pushes, it never spins); a transient failure
  (a flood wait included) puts the want back, backs off with `Account.retryDelay` and frees the slot (R-4, D-b); a
  definite one commits `rejected` (R-5, R-1's end); a commit's end, either result, ends the operation, a newer want of
  the slot then starting.
- Rulings:
  - **One request effect**, `send token key (request : push mark | validate)`, not two (the proofs read one
    constructor; the host switches on `request`).
  - **The state holds no host content** (a page-like confirming stage does not exist here): `State` is not generic, as
    the chat list's; `Stepped H` and the effects carry `H`.
  - **A want leaves `wanted` when it starts** and lives in its `Op` until the commit ends: a change for a running slot
    is a want of its own, unless the running operation already covers it (`State.covers`: same slot, no higher mark, a
    push only if the operation pushes). No want is removed on a commit, so a superseded commit's newer mark is always
    asked (by the want, or by the host's next feed of the stored operation).
  - **Merging**: a newer change or validation merges into the slot's want (the higher mark, a push if either is) and
    moves first; a push makes a validation of the slot redundant (today's `Push(state, thenSync)`'s trailing validation
    is not a separate stage: once the server has the local mark nothing is owed, and later reads elsewhere arrive as
    updates). A want back from a failure merges in place or goes last (it was not changed).
  - **The guard is the host's**: a commit applies when the store's local mark is at or below the plan's mark (a
    `validated` plan carries the server's mark the validation saw, a `pushed` one the mark pushed). That one comparison
    covers "a newer local read or a newer server read update since the request went out wins": either raised the local
    mark above the plan's, or did not change what the plan may write.
  - **A definite answer commits `rejected key mark error`** through the same guard (settle the stored operation unless
    a newer local mark came), so the host logs it and nothing is asked again; not an effect of its own.
  - **`dropped key`** (a slot whose chat is gone) cancels its request, as the topic lists' `unwanted`; the world never
    drops a chat, so only the `#guard`s and Task 6's host use it.

## M6a Task 2: the read state's world

- `Model/ReadStateWorld.lean`: `ReadStateWorld` (slots `RsChat`: key, the server's read mark and top, the store's local
  mark and stored operation `RsOp` push / validate; the machine at content `Token`; effects, requests, the host's
  answer records, inbox, timers), `RsChoice` (quiescent: perform, answer, deliver, fire, `want`; the environment:
  `fail`, `readLocal`, `readElsewhere k mark delivered`, `arrive`, `askValidate`), `RWorld` = the M3 `World` beside it
  (`RChoice`, `RStep`, `RQuiescentStep`, `RReachable`: distinct keys, every slot `owed`), `RsQuiet`,
  `ReadStateSynced`. Tests `Model/Tests/ReadStateWorldTests.lean`: 15 scripted rows (a push settles; a thread's slot; a
  lost read update picked up by a validation; a validation finding the server behind pushes; a push's and a
  validation's commit over a newer mark write nothing; backoff; three at once; the reset; a kill) and 300 seeded random
  sessions of 60 steps checking after each step that no local or server mark goes down and every local mark ahead of
  the server's has its push stored, then quiescence to `ReadStateSynced` with nothing in flight. A temporary false
  `#guard` failed the build; a mutant `settle` without its guard fails four rows and the sessions.
- Rulings:
  - **The answer records**: the host records each answer under its request's token (slot, and the mark the server has:
    the pushed one, or the one the validation read); a commit's content names its record, which it takes. A commit
    applies only when the latest record under its content is its own slot and mark, and the store's local mark is at
    or below the mark; it then settles the stored operation (a validation's also raises the local mark to the server's).
    So the world never trusts the machine's numbers for a write, and a stale record (a validation that turned into a
    push leaves one) is never read: the lookup takes the newest record under a token.
  - **A read elsewhere is one move**: the server's mark goes up and the app's read update either raises the local mark
    (as today's replay keeps the higher) or is lost; only a validation recovers a lost one, and nothing is owed then
    (the server is ahead).
  - **The account reset** writes the server's marks as they are at its commit (the dialogs' answer followed by the read
    updates delivered since, which is what the store would hold): a local mark ahead is kept and its push stored (R-2,
    R-3's helper); every other slot takes the server's mark, its stored operation cleared (the reset clears the table).
  - **Requests fail transiently only** in the world (as M4/M5c's), so `rejected` never runs there; slots are never added
    or removed, so `dropped` is the `#guard`s' alone.
  - **`want`** feeds a stored operation whenever the machine does not cover it (`State.covers`), as the topic lists'
    `want` feeds a viewed hole the machine does not hold: the host's feed of the table's view.

## M6a Task 3: safety

- `Proofs/ReadState/Machine.lean` (`step_noReject`: a step's effects hold no `rejected` commit unless its input is a
  definite answer), `Proofs/ReadState/Safety.lean`. In `ModelProofsCheck` (a temporary false `example` failed it).
- Theorems (`rs_` names, the AxiomCheck environment being shared):
  - `rs_step_main : w.next (.rs c) = some w' → w'.main = w.main`; `rs_main_reachable : RReachable w → Reachable w.main`.
  - `rs_local_never_lowered : RStep w w' → ∀ k, w.rs.localOf k ≤ w'.rs.localOf k` and `rs_server_never_lowered` (the
    same for `serverOf`: a push never lowers the server's mark), both from `rs_step_grows`: every step of the combined
    world (M3 steps through `afterMain` included) changes the slots by a key-keeping map that lowers no mark. They hold
    of any step, reachable or not.
  - `rs_commit_guarded : p.mark < w.localOf p.key → (w.performEffect (.commit t p)).chats = w.chats` (no stale write
    over a newer local mark or read update).
  - `rs_commit_never_below_local`: after a commit, each slot's local mark is as it was, or it is the plan's slot and
    went from at or below the plan's mark to the plan's mark.
  - `rs_owed_always : RReachable w → ∀ c ∈ w.rs.chats, c.server < c.localMark → c.pending = some .push`: a local read
    is never lost (R-1/R-2/R-3 as an invariant); `ext_leaves_readState`.
- The invariant `RsInv` (`rsInv_always`, with `RInv.link`: the read state's core runs exactly when the app's does):
  distinct keys; every slot owed; every recorded answer at or below its slot's server mark (`RsRecords`); no
  `rejected` commit pending and no definite answer in the inbox; nothing pending while the core is down. The commit's
  write keeps slots owed because it applies only with its record found (its mark at or below the server's) and the
  local mark at or below that mark; the reset keeps them owed by storing the push it keeps.

## M6a Task 4: liveness

- `Proofs/ReadState/Live.lean` (`start_live`, `step_live`, `RsLOn`, `rsLInv_always`), `Proofs/ReadState/Liveness.lean`
  (`RsKinds`, `rs_drain`, `rs_quiet_facts`, `rs_cycle`, `rs_cycles`, `rs_main_phase`, `rs_synced_reachable`). In
  `ModelProofsCheck` (a temporary false `example` failed it). Not in `Proofs/Trailing.txt`: proved, standard axioms only.
- The theorem, with no hypothesis beyond reachability:
  `rs_synced_reachable : RReachable w → ∃ w', RQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels,
  ChannelSynced w'.main c.id) ∧ ReadStateSynced w'.rs ∧ RsQuiet w'.rs` (every slot's local mark at or below the
  server's, no operation stored, nothing in flight).
- The run, as M5c's: M3's `run_to_terminal` lifted (`rs_main_phase`: the read state's core runs after it, by
  `RInv.link`); the drain (`rs_drain`: the failed inputs first, then `rsWeight`, which every perform, answer, timer and
  delivered input lowers); then one cycle per stored operation from the quiet world (`rs_cycle`: feed, send, answer,
  commit, end; lowering `rsPending`, the slots with an operation stored). At the end no slot has an operation, so
  `rs_owed_always` puts every local mark at or below the server's.
- Why no hypothesis: the world's failures are transient and not quiescent; a validation cycle never meets a server
  behind the local mark, because a slot behind the server's always has a push stored (owed), and a push stored settles
  in one cycle (the server takes the higher mark).
- The drain's weights: a want weighs what its request does (push 5, validation 9); requests 4 / 8; answers 3 (pushed) /
  7 (state); commit 2; committed 1; timers 3 / 2 / 1. A validation that finds the server behind puts back a push want
  (5) under its answer's 7, so the "never spins" row lowers the measure too.
- Rulings: the measure is per world, not per slot (all stored operations at once); the M3 phase runs first, so a reset
  stored by the account reset's commit is settled by the cycles after it.

## M6a Tasks 5-7: the bindings, the host, the read manager on the core path

- Bindings: `Bindings/Spec.lean` (`Key`, `Answer`, `CommitResult`, `Input` to Lean; `Effect`, `Request`, `Plan`, `Key`
  and `RequestError`, which `Plan.rejected` carries, to Swift; `State` opaque; `readStateInitial`, `readStateStep`) and the
  generator's `ReadState` prefix, the state `ReadStateMachine`. The core's size crossed the budget gate (747,648 bytes,
  730 KiB, over 704 KiB): raised to 768 KiB under the standing "ignore the size budget", as M5c did.
- Host: `SyncCoreHost` runs the machine beside the topic lists' (tables, `showReadStates`, `readStateCommitEnded`,
  `feedReadState`, the step loop, `performReadState`, idle, teardown; main app only). `SyncCoreReadStateExecutors.swift`:
  `SyncCoreReadStateSlot` (a chat, and a thread option), `SyncCoreReadStateStored` (mark, push), the marks (a read id, a
  secret chat's read date, a thread's queued id), the answer box (the host's record: `nothing`, `pushed` with the local
  state sent, `server` with the dialog's read state and the reset epoch, `threadPushed`). `send` push: the chat's local
  read state read at the send, `readHistory` / `channels.readHistory` (+ `markDialogUnread`) or `readEncryptedHistory`
  (the old path's skips kept: a read date of zero, an index-based cloud state); a thread's `readDiscussion` /
  `readSavedHistory` with the machine's mark. `send` validate: `getHistory(limit 1)`, then `getPeerDialogs`. Each request
  once; errors through `syncCoreHistoryFailure` (`historyFillRequestErrorIsDefinite`), Part 0's retry helper not used. A
  chat that is not stored (or a thread whose chat or sub-peer cannot be named) answers definite (logged, settled); a peer
  that cannot be named transient; a non-member channel, a secret chat's validation, no top message or a community dialog
  answer with nothing to write (a push `pushed`, a validation `state` at the local mark read at the send). `commit`: one
  transaction; the guard is the store's local mark at or below the plan's (ruling 4), else `superseded`, nothing written,
  and the slot's stored operation (read in the same transaction) fed back; it writes from the record (ruling 7): a push
  settles (`confirmSynchronizedIncomingReadState`) when `pushedReadStateCoversLocalMark(local, pushed)`; a validation, unless
  `chatListResetEpoch` moved since its send, writes as `validatePeerReadState` (outgoing mark kept at the max,
  `readStateKeepingLocalMark` / `resetIncomingReadStates`); a thread's drops its queued item at or below the mark; a
  `rejected` logs and settles under the same guard.
- The managers: `managedSynchronizePeerReadStates` on the core path feeds each state of the table (every operation with
  the chat's local mark, read in a transaction) to `AccountStateManager.showReadStates`; `managedThreadReadPushes(…,
  stateManager:)` (passed by `AccountTaskManager`) the queued thread reads. The host feeds a new or changed one; an
  ended commit forgets the slot's last value, so the next state of it is fed. The old path's two contexts unchanged.
- Rulings: (1) the push's verify drops the old verify step's equal count: the guard and `pushedReadStateCoversLocalMark`
  (mark and unread mark) decide; with the count, a chat receiving messages faster than a round trip superseded every
  commit and, refed at once, pushed without a backoff. (2) The superseded commit hands the stored operation back read in
  its own transaction, not from the last view (a stale view would push the older mark again until the view caught up).
  (3) `dropped` is not fed: an operation that leaves the table (settled, or cleared by a reset that found nothing owed)
  may still be asked once more by the machine; its commit settles nothing new. (4) A validation that finds the server
  behind the local mark with nothing unread there pushes (the machine compares marks); the old path stores the server's
  lower mark in that case (`localReadMarkIsAheadOfServer` false). (5) A secret chat's push error is classified (transient
  retried, definite settled) where the old path drops it. (6) A thread slot's `validate` (never fed) answers the server at
  0, so a queued mark is pushed.
- `LeanSyncCoreReadStateTests` (core target only): a local read pushed once and its slot settled; three transient
  failures backing off while the fourth chat's push takes a freed slot, then retried and settled; at most three at once;
  a validation finding the server behind pushes, without validating again; a validation's commit over a newer local mark
  writes nothing (the server's answer reports nothing unread, which the write's own keep-the-local-mark rule does not
  cover; with the guard removed it fails: the local mark went from 3 to 1 and 1 was pushed); a definite answer settles
  without a retry; a thread read pushed via `readDiscussion` with its mark. 7/7. `ReadStateFixesTests`'
  `testTheManagersRetriesBackOff` runs the core path's manager on the core target.
- Whole targets: `TelegramCoreTestsLeanSyncCore` 1086 tests, 3 skipped, 0 failures; `TelegramCoreTests` 1086 tests, 84
  skipped (the core path's), 0 failures. Host Lean: `SyncCoreBudgetTest` (after the raise), `SyncCoreLeanTests`,
  `SyncCoreBindingsSmokeTests` pass. The SwiftPM copy was not regenerated (as M5c).

Found by M6a task 8's read-state truth sessions (core small seed 4; both paths): Postbox's `MessageHistoryReadStateTable.applyIncomingMaxReadId` set the local incoming mark to an older incoming read when the chat's top message was outgoing and something was unread, and the caller replaced the queued push with a validation that found the server at the older mark: the user's read was lost (messages unread again, the server never told). Owner, 2026-11-01: "Never lower". Fix: the table keeps the higher of the local and incoming marks (the unread recount unchanged); a mark left ahead is pushed again by Part 0's validation. Postbox `MessageHistoryReadStateTableTests.testAnOlderIncomingReadNeverLowersTheLocalMark`: RED (the mark lowered), then green with the 248 others.

## M6a Task 8: the truth server's read state and the model diff
- Truth world (`TruthShape.readStates`, `withReadStates`; on in the long runs and the flips unless `TRUTH_READ_STATE=0`,
  off leaves every earlier seed's run as it was): each chat's inbox and outbox marks and unread mark, each forum topic's
  mark (`TruthWorld.readMarks`, `TruthTopic.read`), everything read at the start. `messages.readHistory` raises the mark
  with one entry of the account's pts (`TruthEvent.read`, answered `affectedMessages`; the pts and no count when nothing
  moved); `channels.readHistory` raises it with no pts and, on a forum, reads the topics up to it (as the server counts
  unread per message; without it the channel's topic reset wrote topic read 0 over a local read of 11, core seed 5);
  `markDialogUnread`, `readDiscussion`. Reads elsewhere: a private chat's or basic group's in the account's log
  (`updateReadHistoryInbox` / `Outbox` in pushes and differences), a channel's `updateReadChannelInbox` / `Outbox`, a
  topic's `updateReadChannelDiscussionInbox`; one push in four lost. Dialogs and topics answer the real marks, unread
  counts and the unread mark.
- Sessions (`withTruthReadStateSteps`, a stream of their own): `readLocally` (`_internal_applyMaxReadIndexInteractively`),
  `readElsewhere(chat, outbox:, lost:)`, `readTopicElsewhere`, failures of `readHistory`, `channels.readHistory`,
  `getPeerDialogs`, `readDiscussion`. The driver runs `managedSynchronizePeerReadStates` and `managedThreadReadPushes` as
  `AccountTaskManager` does. No local topic read or mark-unread step: those entry points need an `AccountViewTracker`.
- `compare()`, after `converge()` waits for every read-state operation and queued thread read: `readLost` (a stored inbox
  mark above the server's over a message the server still has unread, or a topic mark above the server's; flip seed 7 of
  1-30, core target: a read of user 203, then its history cleared, the push's validation ending on no top message), `readNotApplied` (an inbox or outbox mark below one the app was told for sure: a
  difference or a dialog), `readLowered` (sampled after every step, both paths, over a message the mark reads). Rulings:
  a read's push is not "told" (one during an account pts gap is dropped, the open Q5: old seed 13's topic read), nor a
  topic answer's read (a fill stores a topic only when none is stored, a confirmation stores nothing); a mark lowered over
  no message it reads is accepted (`localReadMarkIsAheadOfServer`, by design).
- Lean model: `Shape.readStates`, marks on `ChatState` / `ChannelState` / `Topic`, `Server.readLog` beside `accountLog`
  (`differenceExt` interleaves them by pts), `markAllRead`, `readElsewhere`, `readTopicElsewhere`, `readMarks`; the four
  read requests and `affectedMessages` / `bool` answers through `answerExt` only (they change the server; `pts_answer`
  holds of `Server.answer`), which also puts every dialog's marks on it (`withReadMarks`); `Dialog.unreadMark`,
  `WireUpdate.readHistoryInbox` / `Outbox`. Canonical forms (dialog marks, read updates and entries, the marks summary,
  topic reads), `testTheCanonicalFormsSeeEveryField`, model-diff operations from their own stream (`MODEL_READS=0`), two
  suite checks (read states, 60 seeds; empty start with small limits, 20). A truth side broken on purpose (unread count
  +1) failed 63 of those 80.
- Found: the Postbox read lowering above (core seed 4); `TruthSessionTests.testAnOlderReadUpdateNeverLowersTheLocalMark`
  is its regression test now.
- Results: Lean ModelProofsTest, ModelLeanTests, SyncCoreLeanTests pass (AxiomCheck 8925 theorems); model diff 1-1000
  ok 1000; the Swift classes (ServerModelDifferentialTests, TruthRequestTests, TruthWorldTests, SyncModelBindingsTests,
  WorldRunTests, the read and topic oracle and smoke tests, the regression test) 41 tests, 0 failures on both targets;
  truth small 1-40 with the extension: old 40/40, core 40/40 (core seed 4 ok after the Postbox fix); flips 1-30 with the
  extension: failing=0 on both targets. `TruthFlipTests` prints a failing seed's report (steps and requests) as the long
  runs do.

## Forum-topic read fixes (both paths)

Owner, 2026-11-01: "Fix both (Recommended)". Found by the read-state truth sessions. RED runs are on `TelegramCoreTests`
with the fix's sources taken back to `HEAD` (the new tests kept); GREEN on both targets, class `ForumTopicReadFixesTests`.

### F-1: a topic's local read is never lowered by a write of its whole record

- Trace (core small seed 115, topic 12 of forum 305): `readLocally` raised topic 12's record to 12 and queued
  `channels.readHistory(305, 12)`; the push failed; the extension poll's `getForumTopics` (the channel's topic reset,
  `applyForumTopicListResets` → `applyLoadMessageHistoryThreadsResults`, both paths) replaced the record with the
  server's read 0; the retried push landed, the server ended at 12 and the app stayed at 0. Also core small 163, 188,
  249, large 42 (likely 92, 165, 177).
- `messageHistoryThreadDataKeepingLocalRead(stored:server:)` (`ForumChannels.swift`): the server's record, with the
  stored incoming read id, unread count and unread mark when the stored record has read further (as
  `readStateKeepingLocalMark` keeps a chat's; no push is queued for it: the topic's read is owed by the chat's queued
  push or the thread's queued read, R-1/R-6). `mergedMessageHistoryThreadData` (M5c's L-5, the core path's pages) is now
  that plus its outgoing-read and top-known maxima, unchanged in result.
- Writers: `applyLoadMessageHistoryThreadsResults` (the old path's topic-list pages, which M5c left byte-for-byte: this
  owner decision changes them; the channel's topic reset on both paths; the saved-messages rebuild),
  `applyResetForumTopic` (`.ResetForumTopic`), `storeFetchedForumTopic` (history fills, the thread-info retry,
  `resolveForumThreads`), `storeFetchedForumThreads`' monoforum branch, `writeFetchedChatListPage`'s thread infos, the
  account reset (`ResetState.swift`: it clears every forum's records first, so it keeps them aside and merges each
  re-listed topic over its old record). Every other `setMessageHistoryThreadInfo` writes a field of the stored record
  (title, flags, notification settings, the unread mark) or a local read.
- Tests: `testTheChannelsTopicResetKeepsALocalReadAhead` (replayed through `FinalStateReplayer.applyReplay` with
  `resetForumTopicLists`), `testATopicListPageKeepsALocalReadAheadAndTakesAServerReadAhead`,
  `testAReplayedTopicResetKeepsALocalReadAhead`, `testAFetchedTopicKeepsALocalReadAhead`,
  `testAFetchedMonoforumDialogKeepsALocalReadAhead`, `testAChatListPageKeepsATopicsLocalReadAhead`. The account reset's
  write has no test of its own (the same helper).
- RED: all six `XCTAssertEqual failed: ("0") is not equal to ("12") - the … lowered the local read` and `("1") is not
  equal to ("0")` (the server's count).
- GREEN: 6/6 on both targets; with `TopicListFixesTests`, `LeanSyncCoreTopicListTests`, `ChatListForumThreadsTests`,
  `ForumThreadInfoRetryTests`, `ForumHistoryFillTests`, `ResetCharacterizationTests`, `ChatListHoleFillTests`,
  `FinalStateReplayerTests`: 31 tests, 0 failures on both (5 skipped on `TelegramCoreTests`).

### F-2: a local forum read reads each topic only as far as the read

- Trace (old small seed 206; also 243 on both targets): reading forum 305 up to stored message 17, with the chat's local
  count 0 after it, set topic 3's `maxIncomingReadId` to its top 18 (`max(top, read)`) whatever the read index; the
  chat's push sent 17, so 18 showed read locally and stayed unread on the server for good.
- `_internal_applyMaxReadIndexInteractively` (`ApplyMaxReadIndexInteractively.swift`, both paths): each topic with
  something unread is read up to `min(top, the chat's read mark)` (the chat's id-based incoming mark after the read,
  which is what its push sends; the read index's id for a cloud index if the chat had none), never lowered: a topic
  whose top is at or below the mark as before (count 0, unread mark cleared, read id at its top); one above it read up
  to its last stored message at or below the mark (`getMessagesWithThreadId`, descending from the mark's message; the
  server reads a topic up to its last message there), its count lowered by its messages from its old read up to that
  message (`getThreadMessageCount`, as a thread's read update does), the unread mark cleared; left when the mark's
  message is not stored or the topic has nothing there above its read. The gate (the chat's count 0) is unchanged.
- A first version read such a topic up to the mark itself; the truth runs then found the app's topic mark above the
  server's (core small 177 `[12, 14, 13]`, 243 and old small 243 `[1, 14, 12]`, old small 206 `[3, 17, 10]`: the mark's
  message in another topic), hence the topic's last message.
- Test: `testALocalForumReadReadsATopicOnlyUpToTheRead` (topics 3: 16, 18 and 5: 14, 17; the chat read 13, count 3;
  read up to 17: topic 3 read 16 with one unread, topic 5 read 17 with none).
- RED: `XCTAssertEqual failed: ("18") is not equal to ("16") - a topic was marked read past the read (its top 18 is
  unread on the server)` and `("0") is not equal to ("1")`.
- GREEN: `ForumTopicReadFixesTests` 7/7 on both targets.

### F-3: the truth oracle reports a topic read lost only over an unread message

- Coordinator, relaying the owner's ruling on flip seed 7 ("this case loses nothing either way, so we should just prefer
  correctness": flag only real losses): `TruthSession.compareReadStates` reports a topic's stored read mark above the
  server's only when the server still has an incoming message of that topic between the two marks, as the chat check
  (`unreadBetween`) does.
- Why: after F-1 and F-2, core small 243 and old small 206 and 243 still reported `readLost channel305 [1, 14, 12]` /
  `[3, 14, 10]`. The app read a topic up to message 14 that the server had already deleted (the deletion not yet
  delivered); the push then read the server's topic only up to its last message left, and the deletion arrived after.
  The mark sits over no message: nothing is lost.
- Test: `TruthSessionTests.testTheOracleCatchesALostTopicReadOnlyOverAnUnreadMessage` (a stored topic read fully on the
  server, the app's mark planted 1000 above its top: not reported; then a message of the topic arrives unread under the
  mark: reported). RED with the old oracle: `XCTAssertFalse failed - [readLost channel305 [1, 1007, 7] (topic: its id,
  the app's mark, the server's)]`. GREEN on both targets, beside `testTheOracleCatchesALostAndAnUnappliedRead`.
- Truth runs with F-1, F-2 and F-3, the extension on, at f88aaa5359 plus this change: small 1-300, core 300/300 and old
  300/300 (206 and 243 ok on both). Large 1-100 at f88aaa5359 (before the oracle change, which only narrows the topic
  check): core 100/100, old 100/100. Every seed of the failing set passes on both targets: core small 92, 115, 163, 165,
  177, 188, 243, 249, core large 42, old small 206, 243.
- Full targets with F-1, F-2 and F-3: `TelegramCoreTests` 1097 tests, 84 skipped, 0 failures; `TelegramCoreTestsLeanSyncCore`
  1097 tests, 3 skipped, 0 failures.

Owner, 2026-11-01, on the oracle change for a read of messages the server then deleted (flip seed 7): "Obviously this case loses nothing either way, so we should just prefer correctness" (flag only real losses; kept, and the topic check given the same rule in 20d22553ac).

M6a gate (final-1101-1550, full sizes, GATE_BASE 6c5b1d58fb so PostboxTests ran): Lean, model diff 1000/1000, world runs ok; PostboxTests 249, 0 failures; truth core 300/300 and 100/100, old 300/300 and 100/100, no chunk failed; both suites 1097 tests, 0 failures; debug build; flips 1-200 failing=0 on both.

Simulator (16:32-16:35, F2DEBEEA, the gate's debug build at 20d22553ac): core path on, a forum, a channel and the comment thread of contest/462 opened: no read request on the core path, and none on the old path for the same comment-thread open (the server still had 298 unread: an anchored open marks nothing read on either path). A read push could not be exercised there (no UI driving in this session); the host tests and the read-state truth sessions cover it. Override Off, checked by the next launch; shut down.

Owner, 2026-11-01: "Yes, approve A1–A6" (the M6b addendum: the per-tag table, concurrency, the .sync pulls ending on a definite answer, consume marking kept, the extensions' loops kept, the truth server and no_lost_change).

## M6b Task 1: the outbox's machine

- `SyncCore/Outbox/{Boundary,Step,Host}.lean`, wired into `SyncCore.Sync` (`outbox`); `#guard`s in
  `SyncCore/Tests/OutboxTests.lean` (built by `SyncCoreLeanTests`; a temporary false `#guard` failed the build).
- The table as data: `Tag` (the addendum's 22 rows: 19 that carry a local change, the app log, the three pulls),
  `TagRule` (`key : KeyKind` global / peer / thread (peer, thread option) / folder / language; `coalescing` replace /
  replaceKeepBase / keepHighest / union / append / keepExisting / onePendingSync; `cancelRunning`; `delay` in ms;
  `merge` threeWay / serverWins / lastWriter / fireAndForget / apply; `background`), `Tag.rule` the table row by row.
- Shape: a `Slot` is a tag and an `EntryKey`; an `Entry` is a slot and a range `first … last` of the operation log's
  indices (a stored entry is one with `first = last`; the core never sees a payload). State: `wanted` (the oldest
  first), `running` (`Op`: token, entry, failures, stage, the request's token, which the commit names), `waiting`
  (per slot: a backoff or a pre-send delay, failures), `nextToken`. Inputs `added entry`, `removed slot`,
  `answered token (ok content | failed error)`, `committed token`, `timerFired token`; effects `send token entry`,
  `commit token request plan` (`applied entry content` / `rejected entry error`), `startTimer token ms`, `cancel token`.
- Rows: at most `limit` = 3 requests at once, one per slot, the oldest ready want first (a slot's wants are ready
  together, so its oldest goes first); a background want (pulls, app log) is ready only when no other want is queued or
  running (A2); a want is queued under its slot where the tag merges (`Coalescing.merges`: all but append and
  onePendingSync), the newer's range merged in (replace, keep highest, union and keep existing are one range union in
  the core: what the host sends from the range is the tag's), and under the entry itself where it appends (each in
  order); a newer entry of a tag that cancels (`TagRule.cancels`: `cancelRunning` and merging) cancels the slot's
  request at its request stage and folds its range into the new want (a commit is not cancelled); a new want of a
  tag with a delay waits on a timer when its slot has nothing queued and no timer (changes meanwhile merge; no second
  timer); a transient failure (flood wait included) puts the want back first among its slot's (append order holds),
  backs off with `Account.retryDelay` and frees the slot (O-6, D-b); a definite answer commits `rejected` (O-6: the host
  removes the entries and logs the reason); a commit's end ends the operation (a timer its slot waits on stays).
- Rulings:
  - **Coalescing is the core's, in memory; the store keeps every entry** until a commit names it. A want carries a
    range of its slot's stored entries, and the host's `send` reads the slot's stored entries in the range (the
    newest's value for the replacing tags, the union for union, the oldest's base for the three-way ones); the commit
    removes what the request carried (the host's record of it, not the core's numbers). So a coalescing slip can delay
    an entry but never drop one (O-1's class), and the core's adders on the core path append (Task 6's).
  - **onePendingSync is append in the core**: saved stickers', GIFs' and recents' changes go each in order; "one
    pending `.sync`" is the host's adder keeping a second `.sync` entry out.
  - **The app log's 50-entry flush is the host's** (the core holds no payload count): the core gives it its 30 s delay.
  - **A delay is per slot, through `waiting`**, as a backoff: a delayed slot's wants are not ready until the timer
    fires; a commit's end keeps a timer its slot waits on (`onCommitted` forgets only a slot's failures).
  - **The commit names its request's token** (`Op.request`), so the host finds what that request carried for both
    plans; the plan's kind is for the host's log and the three-way write.
  - **`removed slot`** (a slot whose chat is gone) cancels its request, as the read state's `dropped`; the world never
    removes a slot, so only the `#guard`s and the host use it.

## M6b Task 2: the outbox's world

- `Model/OutboxWorld.lean`: `OutboxWorld` (the operation logs `stored`, an `ObEntry` per local change: slot and index;
  `nextIndex`; the server's copies `server`; the ghosts `changes` and `rejected`; the machine at content `Token`;
  effects, requests with what they carry, the host's answer records, inbox, timers), `ObChoice` (quiescent: perform,
  answer, deliver, fire, `want i`; the environment: `fail`, `reject` (a definite answer), `change k` (any tag, any
  key)), `OWorld` = the M3 `World` beside it (`OChoice`, `OStep`, `OQuiescentStep`, `OReachable`: empty logs at the
  start), `ObQuiet`, `OutboxSynced`, and `no_lost_change`'s vocabulary (`localChanges`: the changes of the tags not in
  the background; `inOutbox`, `serverReflects`, `superseded`, `definitelyRejected`). Tests
  `Model/Tests/OutboxWorldTests.lean`: 14 scripted rows (a change reaches the server; pinned chats' two changes in one
  request; a commit removes only what its request carried; a superseded mark-read cancelled and folded; O-1's other
  thread its own request; backoff; a definite answer logged; three at once; append in order; a pull waits for the
  others; a kill keeps the logs) and 300 seeded random sessions of 200 steps (eight slots: union, append, two threads'
  mark-reads, pinned and drafts with their delays, a pull, the app log; faults, definite refusals, kills) checking after
  each step that every change is stored, reflected or rejected (and `no_lost_change`'s form), every stored entry is a
  change, and nothing the server, the log or the changes recorded goes; then quiescence to `OutboxSynced` with nothing in
  flight. Across the 300 sessions: 6,248 changes, 2,100 committed in the random phase, 396 definitely refused. A
  temporary false `#guard` failed the build; a mutant host commit that removes every stored entry of the slot (not only
  what the request carried) fails three rows and the sessions.
- Rulings:
  - **The host's record decides a commit**: the host records each answer under its request's token (what the request
    carried, and whether the server took it or refused it definitely); a commit removes exactly that, logged as
    rejected after a definite answer, and does nothing without a record (a transient failure leaves none). So the world
    trusts neither the machine's numbers nor its plan's kind (the plan's kind is for the host's log and the three-way
    write); `no_lost_change` rests on that record, and the machine's part is liveness (Task 4).
  - **One server copy per slot, as the entries it took**: the five merge rules differ in what the host writes back (the
    three-way result, the server's list after a sync), not in what the server has, so the abstraction records the
    request's entries for all of them (`serverReflects c`: the server took a request carrying `c`, coalesced into a
    newer value or not: spec 7's "or a newer one by the tag's merge rule").
  - **`superseded` is in the statement, never needed**: the store never coalesces (Task 1), so every change is stored,
    reflected or rejected (`keptB`, the stronger form the sessions check); the replacing tags' older changes are
    reflected through the request that carried them with the newer.
  - **The background tags run in the world** (a pull and the app log are slots of the sessions) and drain like the
    others; `localChanges` leaves them out of `no_lost_change` and `OutboxSynced`, as the spec does.
  - **Every local change is enabled at any time** (`change k`, any slot, core up or down: Postbox takes the entry); the
    M3 world's steps touch the outbox only at a kill and a launch (the account reset leaves the operation logs alone).

## M6b Task 3: safety

- `Proofs/Outbox/Machine.lean`, `Proofs/Outbox/Safety.lean`. In `ModelProofsCheck` (a temporary false `example`
  failed it). `ob_` names in `Model` (the AxiomCheck environment being shared); the machine's in `SyncCore.Outbox`.
- Theorems:
  - `ob_no_lost_change : OReachable w → ∀ c ∈ w.ob.localChanges, w.ob.inOutbox c ∨ w.ob.serverReflects c ∨
    w.ob.superseded c ∨ w.ob.definitelyRejected c` (spec 7's shape), from `ob_change_kept : OReachable w → ∀ c ∈
    w.ob.changes, inOutbox ∨ serverReflects ∨ definitelyRejected` (every change, background ones too).
  - `ob_step_main : w.next (.ob c) = some w' → w'.main = w.main`; `ob_main_reachable : OReachable w → Reachable w.main`.
  - `ob_server_grows`, `ob_rejected_grows`, `ob_changes_grow` (`OStep w w'`: nothing the server took, the host logged
    or the user changed goes; any step, M3's included); `ob_stored_changes` (the logs hold only changes);
    `ob_commit_removes_only_carried` (a removed entry is in the record of the commit's request);
    `ob_only_commits_remove`; `ext_leaves_outbox`.
  - The machine: `ob_step_noReject` (a `rejected` plan only from a definite answer: O-6's "a transient error never
    ends an entry"); `ob_added_covers` (`s.covers x → (s.step (.added e)).state.covers x`, for distinct running tokens,
    which `ObLOn.nodup` gives every machine the host runs) and `ob_added_covers_new` (the new entry is held): coalescing
    never drops anything, O-1's class included; `ob_slots_always : Reaches s → s.slotsOk` (one request per slot, at
    most 3 at once, whatever the inputs).
- The invariant `ObInv` (`obInv_always`, with `OInv.link`: the outbox's core runs exactly when the app's does): every
  change stored, reflected or rejected; every stored entry a change; every record of an answer the server took holds
  only entries the server has; nothing pending while the core is down. A commit keeps it because it removes only its
  record's entries: the server has them (the record says it took them) or they join the rejected log.
- Ruling: **the coverage theorem is about the machine, `no_lost_change` about the world**: the world's safety rests on
  the host's record (Task 2), so it holds whatever the machine does; the machine's theorems say what it adds (nothing
  held is dropped, no rejection without a definite answer, one per slot), and liveness (Task 4) that it sends
  everything.

## M6b Task 4: liveness

- `Proofs/Outbox/Live.lean` (`start_live`, `step_live`, `ObLOn`, `obLInv_always`), `Proofs/Outbox/Liveness.lean`
  (`ObKinds`, `ob_drain`, `ob_quiet_facts`, `ob_to_send`, `ob_from_send`, `ob_cycle`, `ob_cycles`, `ob_main_phase`,
  `ob_synced_reachable`). In `ModelProofsCheck` (a temporary false `example` failed it, in each file). Not in
  `Proofs/Trailing.txt`: proved, standard axioms only.
- The theorem, with no hypothesis beyond reachability:
  `ob_synced_reachable : OReachable w → ∃ w', OQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels,
  ChannelSynced w'.main c.id) ∧ OutboxSynced w'.ob ∧ ObQuiet w'.ob`, where `OutboxSynced w := w.stored = [] ∧ ∀ c ∈
  w.localChanges, w.serverReflects c ∨ w.definitelyRejected c` (every change of a tag outside the background, so the
  newest of each slot too: `ob_synced_newest`). The logs end empty for every tag, the background ones included (they
  wait only for the others); the claim about the server leaves them out, as the spec does.
- The run, as M6a's: M3's `run_to_terminal` lifted (`ob_main_phase`: the outbox's core runs after it, by `OInv.link`);
  the drain (`ob_drain`: the failed inputs first, then `obWeight`, which every perform, answer, timer and delivered
  input lowers); then one cycle per stored entry from the quiet world (`ob_cycle`: `ob_to_send` feeds the first stored
  entry, and for a tag with a delay performs its timer, fires it and delivers it; `ob_from_send` sends the request,
  the server takes it, the answer commits, the commit removes what the request carried, its end comes back; the logs
  one shorter). With the logs empty, `ob_change_kept` leaves every change reflected or rejected.
- Why no hypothesis: transient failures and definite refusals are environment choices, not quiescent; a quiescent
  answer is the server taking the request; the background condition never blocks the cycle (the machine is idle, so
  nothing else is queued or running).
- The drain's weights: a want 5; `send` 5, request 4, `ok` answer 3, `commit` 2, `committed` 1; `startTimer` 3, a
  timer 2, `timerFired` 1; `cancel` 1; a failed answer 0 (counted first, by `obFails`).
- `step_live`'s new rows against M6a's: a background want's readiness reads the queue (`ready_started`: a start never
  makes another want ready; `advance` keeps every op's entry, so readiness holds across a commit); `removed` now fills
  the free slots too (it can free a background want: without the start `sat` would break), and `onAdded` is a queueing
  step (`enqueue`: the optional cancel, the want, the delay's timer) followed by the start, so one lemma
  (`enqueue_pre`) covers both added paths. Both are Task 1 code changes, made here: behaviour unchanged but for the
  start after `removed`.
- Proof size: `Live` 1,014 lines, `Liveness` 653; the safety's `Machine` 402, `Safety` 466.

## M6b Tasks 5-7: the bindings, the host, the operation-log loops on the core path

- Bindings: `Bindings/Spec.lean` (`Tag`, `EntryKey`, `Slot`, `Entry`, `Answer`, `Input` to Lean; `Effect`, `Plan`, `Entry`,
  `Slot`, `EntryKey`, `Tag` to Swift; `State` opaque; `outboxInitial`, `outboxStep`) and the generator's `Outbox` prefix,
  the state `OutboxMachine`. The core's size crossed the budget gate (801,344 bytes, 783 KiB, over 768 KiB): raised to
  832 KiB under the standing "ignore the size budget", as M6a did.
- Host: `SyncCoreHost` runs the machine beside the read state's (`outboxInFlight`, `outboxTimers`, the registered runners,
  the shown entries per tag, the commits' removals, the answer records, the slots' delay timers; `showOutboxEntries`,
  `stopOutbox`, `recordOutboxAnswer`, `feedOutbox`, the step loop, `performOutbox`, teardown; main app only). Not part of
  `channelWorkSettled` (the truth sessions' settle runs no outbox loop yet; Task 8 decides). `AccountStateManager`
  passes `showOutboxEntries` / `stopOutbox` through.
- `SyncCoreOutboxExecutors.swift`: `SyncCoreOutboxAttempt` (one send: each request once), the `once:` forms of
  `requestRetryingTransientErrors`, `requestRetryingTransientErrorsEndingOnDefiniteAnswer` and
  `syncCoreRetryRequestIfNotFrozen` (nil: the old helper, so the old path is unchanged), `SyncCoreOutboxLogSlot` (tag,
  log peer, thread) and its Lean key, `SyncCoreOutboxRunner` (the loop's request code and its pick), `SyncCoreOutboxRecord`
  (the host's record), `syncCoreOutboxLoop` (the managers' feed), `syncCoreOutboxSend` / `syncCoreOutboxCommit`.
- The loops on the core path (each manager's branch, when its state manager has the core on; the old path's code
  unchanged but for a `once` parameter defaulting to nil on each request function and the extracted
  `appLogEventsBatch` / `pollPeerStories`):

  | Tag | Pick | What the send runs | Notes |
  |---|---|---|---|
  | Pinned chats, pinned saved chats | oldest (its base) | `synchronizePinnedChats` / `synchronizePinnedSavedChats` | the machine's 2 s replaces the loop's `delay(2.0)` |
  | Grouped peers | batch from its entry (100) | `synchronizeGroupedPeers` over the batch | as the loop batches |
  | Installed stickers, masks, emoji | oldest (its base) | waits for `isUpdating` false, then `synchronizeInstalledStickerPacks` | its merge writes as it goes |
  | Featured packs seen | all, ids united | `synchronizeMarkFeaturedStickerPacksAsSeen` | |
  | Saved stickers, saved GIFs, recent stickers | oldest (one entry) | `synchronizeSavedStickers` / `…SavedGifs` / `…RecentlyUsedMedia` | `.sync` through `managedSavedStickers` / `managedRecentGifs` / `managedRecentStickers(once:)`: ends on a definite answer (A3) |
  | Consume contents | all, ids united per peer | `synchronizeConsumeMessageContents` | A1's union |
  | Mark all mentions / reactions / poll votes | newest (highest) | `synchronizeMarkAllUnseen…` | keyed (peer, thread), A1 |
  | Drafts | newest | `synchronizeChatInputState` (the upload wait in it) | keyed (peer, thread); the running flag is "any queued"; media held by the core path's helper |
  | Cloud remove / clear / leave | oldest (one entry) | `removeMessages` / `removeChat` / `_internal_clearHistory` | `Account`, main app only |
  | Viewed stories | newest (highest) | `pushStoriesAreSeen` | `Account`, main app only |
  | Chat-list filters | oldest | `synchronizeChatListFilters` (and its `updateDialogFilter`s) | the featured filters and the initial `.sync` as the old loop |
  | App log | batch from its entry (50) | `appLogEventsBatch`, `sendAppLogEvents(once:)`; carries what the batch took | background; the host fires the 30 s delay early at 50 entries or a `.sync` |
  | Peer stories | oldest | `pollPeerStories(once:)` | background; `Account`, main app only |
  | Localization | oldest | `synchronizeLocalizationUpdates` | background |
  | Emoji keywords | oldest | `synchronizeEmojiKeywords` | background, per language (the log's peer is the code's hash) |

  Every tag commits the same way: the record's entries removed from the log in one transaction, a definite answer
  logged (`SyncCoreOutbox`). Not moved: secret chats (out of M6), autosave items (tag 23, unchanged), the share
  extension's and Siri's four loops (A5: `Account` passes `mainApp: !supplementary` / no state manager there), the
  pending message actions (not operation logs). No loop had to be left out.
- Rulings:
  1. **The log may coalesce** (refines Task 1's ruling 1): the adders stay as they are (shared with the old path and the
     extensions, called from engine code without a state manager), so the store does not keep every entry: an adder
     that replaces, keeps the highest or unites removes the older entry in the transaction that adds the newer. Such an
     entry was superseded by its tag's rule (spec 7's `superseded`, which the world never needed). The host feeds an entry
     new in the log as `added` (the machine folds it into the slot's want, cancelling a running request where the tag
     cancels) and a slot left with no entry other than by its own commits as `removed`; a coalesced-away entry whose
     successor is in the same state needs nothing (its successor's `added` covers it, and the commit's removal of an
     entry already gone is a no-op).
  2. **One request each, the transient ones ending the send** (`SyncCoreOutboxAttempt`): a transient error makes its
     request never answer, so nothing after it in the loop's code runs (no local write, no fallback), and the send
     answers `failed transient` at once; the machine asks the entry again after the backoff. A definite answer goes to
     the loop's own handling, as after Part 0, and is the send's answer unless a later request of the send is taken
     (a faved sticker's FILEREF_INVALID revalidated and saved again, a channel that cannot be deleted left instead): then
     `ok`. Requests outside the helpers (the folders' missing-peer resolution, the uploads) are as they were.
  3. **The pick is the tag's, and the record decides** (ruling 2): the send hands the runner the newest, oldest, all, or
     a batch of the slot's stored entries in the want's range; the request carries every entry of the range (the
     replaced ones were superseded), and a batching tag (grouped peers, the app log) carries the stored entries after it
     too, as those loops batch: the later wants then find their entry gone and send nothing. A want whose entries are
     all gone answers `ok` with nothing carried.
  4. **A loop's local writes stay in its request code**: the three-way merges (pins, installed packs, folders) write as
     they go, between their requests, as on the old path; the commit removes the entries. Moving those writes into the
     commit would mean rewriting each merge around a recorded answer, which this task does not do; the record still
     decides what the commit removes.
  5. **A loop that stops forgets its slots**: `AccountTaskManager` disposes its tasks whenever the account updates; the
     core path then feeds `removed` for each slot of the tag (their requests cancelled, as the old path's disposal
     cancels its runs), and the next start feeds the log again. A commit in flight ends on its own (the machine does not
     cancel one), and the slot stays busy until it does, so a re-added entry is read after its removal.
  6. **The app log's flush is the host's** (Task 1's ruling 3): the host knows the slot's delay timer as the one started
     in an `added` step, and fires it early when the feed says 50 entries or a `.sync` are queued.
  7. **A send whose loop is not running** (a want left from before a stop) answers transient: asked again after the
     backoff, by when the loop's next start has fed the entries again.
- Behaviour changes on the core path (the old path unchanged): at most three requests at once across all tags (one per
  slot), the pulls and the app log only when nothing else is queued or running (A2); drafts and the mark-all reads keyed
  by (peer, thread) and consume ids united (A1); the saved stickers', GIFs' and recents' `.sync` end on a definite answer
  (A3); drafts wait the tag's 2 s before the upload instead of 2 s after it; the window over a log is 100 entries (it was
  10 for most loops); a transient error retries the whole entry after the backoff, where Part 0 retried the request in
  place.
- Tests: `LeanSyncCoreOutboxTests` (core target only): an entry sent once and removed after the answer (consume); a
  transient failure retried after the backoff with the slot freed (viewed stories: three peers fail, the fourth goes
  before any retry, the retries at least 0.15 s after the failures); a definite answer removes without asking again
  (deletion, 400); at most three keys at once; a newer draft cancels the running request (never released) and goes
  after the delay; an appended deletion waits for the running one; a pull waits until nothing else is pending; the app
  log flushes at 50 entries, and after 30 s with two. 9/9. `OutboxFixesTests` (34) and `AppLogEventPrivacyTests` (21) on
  the core target: 55/55 (the Part 0 loops built with a state manager run on the core path there).
- Whole targets: `TelegramCoreTestsLeanSyncCore` 1106 tests, 3 skipped, 0 failures; `TelegramCoreTests` 1106 tests, 93
  skipped (the core path's), 0 failures. Host: `SyncCoreBudgetTest` (after the raise), `SyncCoreLeanTests`,
  `SyncCoreBindingsSmokeTests`, `BindingsGeneratorTests` pass. The SwiftPM copy was not regenerated (as M5c, M6a).

## Pinned chats: a server's list keeps a queued local change and re-bases it (both paths)

Found by M6b task 8's outbox truth sessions: core target, `TruthSessionTests/testOutboxSessionsSmoke` seed 4
(`makeTruthSession(seed: 4, shape: TruthShape.small.withOutbox, topicListSteps: false, readStateSteps: false,
outboxSteps: true)`, `pts_total_limit` 16). A local reorder (step 13) queued the pinned entry with base `[203,801]`; the
app was killed and failed its retries, so the entry stayed queued; two resets (steps 66 and 154) replaced the app's
pinned list with server-read lists and left the base; the app then unpinned 302 (step 162), the adder keeping the old
base. The sync merged B `[203,801]`, L `[301,202,801,203]`, S `[301,202,203,302]` into S (302 not in the base read as
the server's addition): no `reorderPinnedDialogs`, the unpin undone.

Owner, 2026-11-01: "Keep local, re-base" — while a pinned-chats entry is queued for the folder, the writers that replace
the local pinned list with the server's keep the local pinned list and move the queued entry's base to the server's list
they just read; with no queued entry they write as today. Both paths.

- `setServerPinnedItemIds` (`State/PinnedChatsServerWrite.swift`, new) at the account reset (`ResetState`), the
  chat-list first page (`writeFetchedChatListPage`) and the replay's pinned-order push with the same chats (`.reorder`):
  with an entry queued, the local list is kept with the server's own changes since the entry's base applied (the merge
  the entry's sync makes, `mergedPinnedItemIds`, the formula of `synchronizePinnedChats`), and the entry's
  `previousItemIds` becomes the server's list. Ruling: keeping the local list exactly while moving the base to the
  server's would read every chat the server added since the old base (another device's pin, in the list just read) as
  removed locally, and the sync would unpin it on the server; so the server's own changes are applied with the local
  ones kept — the local changes are what is kept. With no change since the base the merge is the server's list.
  The pin and unpin pushes (deltas on the local list) are unchanged.
- Test: `PinnedChatsRebaseTests.testAResetKeepsAQueuedReorderAndALaterUnpinReachesTheServer` (three pins synced, a local
  reorder queued and the app killed, another device pins a fourth chat, the relaunch resets, the app unpins one: the
  server ends with the app's order, the unpin and the other device's pin). RED with the three call sites taken back to
  `HEAD`, both targets: `XCTAssertEqual failed: ("[203, 801, 202, 201]") is not equal to ("[201, 801, 202, 203]") - the
  reset did not keep the local reorder` and `("[user203, chat801, user201]") is not equal to ("[user201, chat801,
  user203]") - the local unpin or the reorder was lost`. GREEN on `TelegramCoreTests` and
  `TelegramCoreTestsLeanSyncCore`.

## Drafts: newer wins (both paths)

Found by M6b task 8's outbox truth sessions (old small seed 8, `TRUTH_EXTENSION=1`; also old 24, core 33): another
device's draft of channel 302 (clock 2) was pushed only after the user's newer local draft (clock 7); the replay applied
it over the local one (`applyUpdateChatInputState` → `_internal_updateChatInputState`, no date check) and the drafts loop
sent the older text (`saveDraft` #70): the user's draft lost on both the app and the server.

Owner, 2026-11-01: "Newer wins" — an incoming `updateDraftMessage` is applied only if its date is at or after the local
draft's timestamp, as `_internal_applyFetchedChatInputStates` already guards; an older one is skipped and logged, and the
local draft keeps syncing. Both paths.

- `AccountStateMutationOperation.UpdateChatInputState` carries the server's date of the draft (`draftMessage.date`, a
  dated `draftMessageEmpty`'s); `applyUpdateChatInputState` skips one dated before the local draft's timestamp (thread
  drafts included), logged under `State`. Undated, or over no local draft: applied as before (a local clear keeps no
  timestamp, so an older draft still lands over it: outside the owner's rule).
- Harness: the sessions' draft steps move the truth world's clock on by a second (`TruthWorld.tickClock`, not a model
  mutation), so drafts are dated in the order made, as on a real device and server; a cleared draft's push is dated.
- Test: `DraftNewerWinsTests.testAnOlderServerDraftNeverOverwritesANewerLocalOne` (another device's draft pushed after the
  user's newer one: skipped, the local one reaches the server; a newer one from another device then applied). RED with
  the guard disabled, both targets: `("elsewhere 1") is not equal to ("local 2") - the older server draft overwrote the
  newer local one`, `("Optional("elsewhere 1")") is not equal to ("Optional("local 2")") - the local draft did not reach
  the server`. GREEN on both targets, with `PinnedChatsRebaseTests`, `OutboxFixesTests`, `LeanSyncCoreOutboxTests`,
  `FinalStateReplayerTests` (47 tests each, 0 failures).

## M6b Task 8: the outbox in the truth server and the model diff

- Coordinator (ruling 6 of tasks 5-7, decided here): **the outbox is not part of `channelWorkSettled`**. Its delays (2 s)
  and backoffs are timers, and the old path's loops are not awaited by a settle either: both paths settle alike, and
  `converge()` drains the outbox by waiting for the operation logs its steps queue (pinned chats, grouped peers, drafts,
  cloud deletions) to empty (a definite answer drops an entry too, so empty is the rule on both paths).
- Covered tags: pinned chats (root folder: `getPinnedDialogs`, `reorderPinnedDialogs` with force), the archive
  (`folders.editPeerFolders`; a move is an entry of the account's pts, `updateFolderPeers`, in pushes and differences;
  archiving unpins), drafts (`saveDraft`, top-level chats; elsewhere pushed as `updateDraftMessage`, dated; dialogs carry
  none), cloud deletions (`messages.deleteMessages`, `channels.deleteMessages`, `messages.deleteHistory` as the app's
  clear of a private chat or basic group). Skipped: chat-list filters (their own loop with the featured filters and a
  structured payload; deferred), viewed stories (no stories in the world), installed stickers and saved GIFs (no sticker
  world), pinned saved chats (their merge is commented out), consume, the mark-all reads, the app log, the pulls.
- Truth world (`TruthShape.outbox`, `withOutbox`; on in the long runs and the flips unless `TRUTH_OUTBOX=0`, off leaves
  earlier seeds as they were): the copies (`pinned`, `archived`, `drafts`) and the answers above; changes elsewhere
  (`pinElsewhere`, `archiveElsewhere`, `draftElsewhere`) pushed or lost one time in four; `tickClock` dates drafts in the
  order made. Sessions (`withTruthOutboxSteps`, a stream of their own): local pin/unpin (`_internal_toggleItemPinned`),
  reorder (`_internal_reorderPinnedItemIds`), archive (`_internal_updatePeerGroupIdInteractively`), draft (the entry
  queued and the state stored), delete (`deleteMessagesInteractively`), clear (`_internal_clearHistoryInteractively`);
  `failNext` of the seven outbox requests, 500 or 400. The driver runs the pinned chats' and grouped peers' loops as
  `AccountTaskManager` does and the drafts' and deletions' as `Account` does in the main app.
- `compare()`: `changeLost` (the newest local change of each key not on the server unless refused for sure; deleted or
  cleared messages still on the server; a local reorder that is the newest pinned change); `wrongPinned` and
  `wrongFolder` made outbox-aware. Rulings (owner's "prefer correctness": flag only real losses), each from a traced
  seed of truth small 1-40: a pin judged against the queued entry's base as the three-way merge reads it (old 29: pinned
  and unpinned locally while another device pinned it); a later archive supersedes a pin (old 15, 18: Postbox unpins an
  archived chat, and the world now unpins on archive too, Lean included); a change clocked before the app makes it (old
  26: the grouped-peers loop sent the entry, refused, before the step recorded the change); an archive recorded only
  when the app's folder moved (34: a cleared basic group is `notIncluded`); a pin only of a chat the app lists (old 10:
  after a reset an archived chat is `notIncluded` until the archive's page, and pinning it put it in the root list); a
  refused deletion or clear excused in `missing`, `wrongTop` (38) and `stale` (12, 13); a chat listed by its draft's time
  is listed with no message (11, 20: Postbox's pseudo index id 1); pushes of a pinned order or a draft are not told for
  sure, the open Q5 as for reads (core 4, 11, 22, 24, 40: each draft or order pushed while the app fetched a difference
  for an account pts gap, request #49 of core 40); on a session that runs the old path a second local archive move of a
  chat is not judged (old 2: a move answered but not yet removed when the app was killed was sent again after the newer
  one, the survey's known minor "grouped-peer batches can run out of order", left by decision 0; the core path's outbox
  machine sends a slot's appended entries one at a time, in order).
- Product bugs the sessions found, each fixed in its own commit first: the pinned chats' stale base (core smoke seed 4,
  35c034612f) and drafts newer wins (old small 8, ee318264b2).
- Lean model: `Shape.outbox`; `Server.pinned`, `archived` (archiving unpins), `drafts`, `folderLog` (interleaved into
  `differenceExt`); `editFolders`, `pinnedElsewhere`, `draftElsewhere`, `outboxCopies`; the six requests through
  `answerExt`; `chatListPage` (the root list's first page leads with the pinned chats; the archive), `getPinnedDialogs`;
  `Dialog.pinned`, `folderId`; `WireUpdate.folderPeers`; `WireAnswer.affectedHistory`, `boxedUpdates`. Canonical forms
  (dialog flags, folder updates and entries, the copies, the new answers), model-diff operations from their own stream
  (`MODEL_OUTBOX=0`), two suite checks (outbox, 60 seeds; empty start with small limits, 20). A truth side broken on
  purpose (a draft saved with an extra letter) failed 78 of those 80.
- Results: Lean ModelProofsTest, ModelLeanTests, SyncCoreLeanTests pass; model diff 1-1000 ok 1000; the truth and model
  classes (ServerModelDifferentialTests, TruthRequestTests, TruthWorldTests, SyncModelBindingsTests, WorldRunTests,
  TruthSessionTests, TruthSecondWriterTests, PinnedChatsRebaseTests, DraftNewerWinsTests) 0 failures on both targets;
  truth small 1-40 with the extension: core 40/40, old 40/40; flips 1-30 with the extension: failing=0 on both.

## Grouped peers: the old loop sends its batches one at a time, in order (old path)

Found by M6b task 8's outbox truth sessions (old small seed 2, excused there as the survey's known minor defect left by
decision 0): the old path's grouped-peers loop started each view emission's new entries at once, beside a batch still
running, so two moves of one chat could reach the server out of order (an archive answered but not yet removed when the
app was killed was sent again on relaunch after the newer unarchive, and won).

Owner, 2026-11-01: "Fix old path (Recommended)" — the old loop sends its batches one at a time in log order, as the core
path's outbox machine does.

- `ManagedSynchronizeGroupedPeersOperationsHelper.update` starts a batch only when no earlier one is running, with every
  queued entry, oldest first (by merged index); the batch's entries are removed when it ends and the view's next emission
  starts the next batch. The batch's request is unchanged (one `folders.editPeerFolders` with the entries in order).
- Oracle: the excuse in `compareOutbox` ("a second local archive move of a chat isn't judged on the old path") is
  removed; every local archive move that is the newest of its chat is judged on both paths.
- Test: `OutboxFixesTests.testGroupedPeersSendASecondMoveOfAChatOnlyAfterTheFirst` (the archive's request held, the chat
  unarchived, the archive answered with a transient error: the unarchive goes only after the archive's retry). RED on
  `TelegramCoreTests` with the loop at `HEAD`: `XCTAssertFalse failed - the unarchive was sent while the archive was in
  flight: ["updates.getDifference", "folders.editPeerFolders", "folders.editPeerFolders"]`, `the archive reached the
  server after the unarchive: ["archive", "unarchive", "archive"]`. GREEN: `OutboxFixesTests` 35 tests, 0 failures, on
  `TelegramCoreTests` and `TelegramCoreTestsLeanSyncCore`.

## M6b gate triage: the outbox oracle's merge-aware rulings (harness only)

The full gate at e6694bb223 (`build-input/m5-gate-run/final-1101-2114`) failed truth small/large on both paths and flips
5, 53, 57, 64 on both targets, mostly on seeds above 40 where the outbox steps now run. Each kind traced on a seed
(failing reports now print the outbox's changes by clock, the definite refusals and the server's copies; a local reorder
logs the app's pinned list):

- `changeLost (pinned reordered locally to [A,B] at t, the server's [A,B,C])` (core small 59, 69, 70, 93, 155, 170, 180,
  199 traced; large 17, 30, 43, 63, 70, 78 pass under the ruling): oracle. Each traced one is the three-way merge working (`mergedPinnedItemIds`): C was
  pinned elsewhere before the reorder and the app was not told (seed 170: `pinElsewhere(user202, lost)` at clock 11, the
  reorder at 13, the server `[301, 203, 202]`); the merge keeps the server's additions after the local chats. Seeds 198,
  242, 79 (and 146, passing now) lack a reordered chat on the server: unpinned elsewhere before the reorder (198: 302 at clock 10, the
  reorder at 11; the merge's remote removal) or archived later (242: user202 archived elsewhere at 15). Ruling: a local
  reorder that is the newest pinned change is judged as the merge makes it: the reordered chats keep their local order,
  and each is on the server unless unpinned elsewhere as its newest pin change before the reorder, archived later, or
  archived on the server at the end; the server may keep chats it pinned meanwhile.
- `changeLost X (pinned locally at t, the server's pinned chats [...] without X)` (core small 239, 271, 79; old 57, 239,
  283; large 37, 59, 79): oracle. X was archived elsewhere one clock before the app pinned it (239: archived elsewhere at
  3, pinned at 4; 271: 14 and 15), the app told only afterwards; the server ends with X archived, and the app unpinned it
  when told (Postbox unpins an archived chat). Ruling: an archive the server ends with supersedes a local pin, as a later
  archive's does (an archived chat is not pinned in the root list; the folder is judged by the archive check).
- `missing ... (pinned, outside the tag's holes)` (core large 7, old small 160): oracle. A deletion the app made and a
  definite answer refused (`failNext(channels.deleteMessages, 400)`) leaves the message on the server; `compare()`
  excused it, the opened threads' and pinned lists' checks did not. Ruling: excused there too.
- Flips 5, 53, 57, 64: the same two pin kinds.
- `TelegramCoreTestsLeanSyncCore` "crashed after 10 tests": not a crash, and not load: bazel's test timeout (`-- Test
  timed out --` in `TruthSecondWriterTests`, 900 s after the start, `TruthFlipTests`' 200 default seeds having taken 9
  min); alone it times out at the same place. Both suites' `timeout` is now `eternal` (3600 s; the old path's ran 767 s).
  The suite alone then: 1112 tests, 3 skipped, 0 failures, in 1249 s.

Product bugs, reported to the owner, not fixed (each pre-existing on both paths, reached now by the outbox steps' local
deletions, clears and archive moves):
- P1 `ghost` (core/old small 141, old large 6 with its `wrongTop`): a channel reset (`getPeerDialogs`,
  `resetChannels` on the old path, the core's reset commit) stores the dialog's top message without the recent-deletions
  filter (`fetchedMessagesWithoutRecentDeletions`, D2), so a message the app just deleted comes back (141: deleted
  locally, the reset after a rejoin restored post 5, the deletion's answer moved the pts over it).
- P2 `ghost` (core/old small 181, old small 237): a local clear records as recently deleted only the messages stored;
  a history fill in flight brings older messages never stored and writes them under the cleared top (181: the fill held,
  the chat cleared, the fill released: posts 9-26 back after the server cleared them).
- P3 `ghost` (core large 30; inferred from the steps, not probed): the record of recent deletions is per process;
  post 571 deleted locally at step @70, the app relaunched at @74 with the deletion's request sent again after it; a
  deletion still queued at a relaunch is not in the record, and a fetch stores the message again before the deletion reaches the server, whose answer moves the pts
  over it.
- P5 `noConvergence` (core small 211, old large 37): a post stored though the record holds it as deleted (a deletion the
  server refused, the post stored again by a path without the filter: the reset of P1, or a fetch after a relaunch as in
  P3; which path stored old large 37's post 2 is not identified): the validation's answer skips it under D2 every round, so it never gets the pts that marks it valid (`core
  validation: not storing [301:7]` every round).
- P4 `wrongFolder` (old small 165): an archive chat-list page requested before a local unarchive reached the server is
  written after the server's folder update (the page waits for its pinned-dialogs fetches): the chat goes back to the
  archive (probe: `folder update 203 -> 0` at 13.049, `page write group(1) chats [203]` at 13.494). The core path's
  commit has the same writer and no guard; it passed this seed by timing.

Results (`TRUTH_EXTENSION=1`, via `run-truth-parallel.sh`, one run at a time; failures left are P1-P5 only):

| Run | core | old |
|---|---|---|
| truth small 1-300 | 297/300 (141 P1, 181 P2, 211 P5) | 296/300 (141 P1, 165 P4, 181 P2, 237 P2) |
| truth large 1-100 | 99/100 (30 P3) | 98/100 (6 P1, 37 P5) |
| flips 1-200 | failing=1 (50 P2) | failing=1 (50 P2) |
| truth/model classes (10 classes, 108 tests) | 0 failures | 0 failures |

The Lean model is unchanged (no model diff run). Old small 1-300 has no archive `changeLost` with the old path's excuse
removed (Part 1's commit).

## P1-P5: the owner's rulings on the gate triage's product bugs (both paths)

Owner, 2026-11-02, on P1, P2, P5: "Fix all three (Recommended)"; on P3: "Fills skip queued deletes (Recommended)"; on
P4: "Keep local folder (Recommended)". Each fix is its own commit, with its test (`DeletedMessageReturnTests`,
`ArchivePageKeepsLocalFolderTests`). RED: all five ran against the code before the fixes on `TelegramCoreTests`, each
failing as quoted below. None is in the Lean model (client-side storage rules: the record of recent deletions, the
chat list's folder write), so the model and its proofs are unchanged; Postbox is untouched.

- P1, a channel reset's top messages through the recent-deletions and recent-edits filters, as the account reset's:
  `applyPeerDialogs` (`ChannelPolling.swift`, both paths' reset) builds its state in a Postbox transaction and filters
  the messages it adds; `resetChannels` and the core's `.dialog` request record when they went out (`sentAt`, carried
  by `SyncCorePeerDialogsBox`). RED: `testAChannelResetDoesNotStoreATopPostDeletedWhileItWasInFlight`: `XCTAssertNil
  failed: "Postbox.Message" - the reset stored again a post deleted while it was in flight`.
- P2, a local clear records 1...top: `_internal_clearHistoryInteractively` (whole chat, no thread) calls
  `deleteMessagesInRange(1...top)` after the clear, before the history-cleared message. RED:
  `testAFillInFlightDuringALocalClearStoresNothingUnderTheClearedTop`: `XCTAssertNil failed: "Postbox.Message" - the
  fill wrote a message back under the cleared top` (12 and 10).
- P3, fetches skip queued deletions: `fetchedMessagesWithoutRecentDeletions` also skips the ids of the peer's queued
  `CloudChatRemoveMessagesOperation`s and, for a queued whole-chat `CloudChatClearHistoryOperation` (no thread, no date
  range), ids up to its top (a clear is a range deletion; included with the removals as the same relaunch case).
  Applied wherever the D2 filter is (fills, resets, chat-list fill, validation, topic list, calendar). RED:
  `testAFillSkipsTheIdsOfAQueuedDeletionUntilTheEntryIsGone`: `XCTAssertNil failed: "Postbox.Message" - the fill stored
  a message whose deletion is queued`; with the entry removed the next fill stores it.
- P5, validation skips under the rule only a message not stored: `fetchedMessagesWithoutRecentDeletions(keepingStored:)`,
  true at the three validation sites (`validation`, `thread validation`, `core validation`). RED:
  `testAStoredPostOnTheRecordOfRecentDeletionsValidates`: `XCTAssertTrue failed - a stored post on the record of recent
  deletions never validated`.
- P4, a chat-list page keeps a queued move's folder: `writeFetchedChatListPage` skips the inclusion write of every chat
  a queued `SynchronizeGroupedPeersOperation` moves (logged), on both paths (the core's commit calls the same writer).
  RED: `testAnArchivePageKeepsAQueuedLocalUnarchive`: `XCTAssertEqual failed: ("Optional(Postbox.PeerGroupId.group(1))")
  is not equal to ("Optional(Postbox.PeerGroupId.root)") - the archive's page wrote the archive over a queued local
  unarchive`; with no entry queued the page writes the server's folder as before.
- GREEN (all five): on `TelegramCoreTests` the new classes with `HistoryFillRecentDeletionTests`,
  `ChatListRecentDeletionTests`, `HistoryValidationSafetyTests`, `ChannelSyncCharacterizationTests`, `OutboxFixesTests`:
  69 tests, 0 failures; on `TelegramCoreTestsLeanSyncCore` the same and `LeanSyncCoreValidationTests`: 78, 0 failures.
- Truth after the five fixes (8aa05d7e5b, `TRUTH_EXTENSION=1`, one run at a time): core small 1-300 300/300, core large
  1-100 100/100, old large 1-100 100/100, flips 1-200 failing=0 on both targets; old small 1-300 299/300: seed 165 still
  `wrongFolder user203 (app group(1))`. P4's ruling keys on a queued entry, and in 165 the unarchive's request succeeded
  (its entry removed, the server's `updateFolderPeers` applied at 13.049) before the archive page requested earlier was
  written (13.494): no entry was queued when the page wrote. Reported to the owner, not fixed.

## Seed 165: a chat-list page skips the folders changed since its request (both paths)

Owner, 2026-11-02: "Skip folders changed since request (Recommended)": a chat-list page writes no folder for a chat whose
folder changed after the page was requested (a local move or a server folder update), by a per-chat change counter
read when the request goes out. And on P3's clear part (a queued whole-chat clear's ids up to its top skipped too):
"Keep it (Recommended)", no change.

- Postbox: `ChatListFolderChanges` (in memory, per process: a global mark and each chat's latest change),
  `Transaction.noteChatListFolderChange`, `chatListFolderChangeMark`, `chatListFolderChanged(_:since:)`. Noted by the
  local move (`_internal_updatePeerGroupIdInteractively`, when the inclusion changes) and by the replay's folder update
  (`applyUpdatePeerChatInclusion` with `changedGroup`). Read before the request by the old path's `fetchChatListHole`
  and the core's `syncCoreChatListSend` (carried in `SyncCoreChatListPageBox.folderChangeMark`); `writeFetchedChatListPage`
  keeps the stored folder of a chat changed since, alongside 8aa05d7e5b's queued-entry rule (kept: a move made before
  the request but not yet on the server is not a change after the mark). No launch cost: a page in flight does not
  survive a relaunch (the old path's signal and the core's in-memory box die with the process), so a mark starting at 0
  after one is never compared with an older page's.
- Tests: `ArchivePageKeepsLocalFolderTests.testAnArchivePageRequestedBeforeAnAnsweredUnarchiveKeepsTheRootList` (seed
  165's order: the archive page held, the chat unarchived, its entry removed, the server's `updateFolderPeers` pushed and
  applied, the page released) and `testAPageRequestedBeforeAServerFolderUpdateKeepsTheUpdatedFolder` (a root page held,
  another device archives the chat, pushed). RED on `TelegramCoreTests` before: `("Optional(Postbox.PeerGroupId.group(1))")
  is not equal to ("Optional(Postbox.PeerGroupId.root)") - an archive page requested before the unarchive put the chat
  back in the archive`, `("Optional(Postbox.PeerGroupId.root)") is not equal to ("Optional(Postbox.PeerGroupId.group(1))")
  - a root page requested before the server's folder update moved the chat back`. GREEN with the chat-list, pinned and
  outbox classes: 63 tests, 0 failures, on both targets. Postbox's `ChatListFolderChangesTests`; PostboxTests 251, 0
  failures.
- Results at d91b55d7bd (`TRUTH_EXTENSION=1`, one run at a time): the debug app build 0 errors; old small 165 ok; truth
  small 1-300 300/300 and large 1-100 100/100 on both paths; flips 1-200 failing=0 on both targets. The intermediate
  commits 214511352a-8aa05d7e5b were not built one by one: a separate worktree needs every submodule cloned and a cold
  bazel output base; each changes files the later ones leave or extend compatibly, and the final tree is the one tested.

## M6b final gate and simulator

Gate (final at 8417e8b294, `GATE_BASE=fcce095fca`, 10:45-11:41): green. Lean, snapshots, the model diff 1-1000, the world
runs, PostboxTests 251; truth core small 300/300, large 100/100, old small 300/300, large 100/100; both suites 1120 tests,
0 failures; the debug build; flips 1-200 on both, failing=0.

Simulator (11:42-11:44, F2DEBEEA, the gate's debug build, a cache hit of d91b55d7bd's app sources): the core path launches
(`runs on the Lean sync core: true`), its chain ends, the pinned list is fetched (`messages.getPinnedDialogs`) and the
chat list renders its pins, the archive and a draft; history preloads fill. No outbox change could be made there (no UI
driving in this session); the host tests, the outbox truth sessions and the flips cover them. Override Off, checked by
the next launch (`runs on the Lean sync core: false`); F2DEBEEA and K2 shut down.
