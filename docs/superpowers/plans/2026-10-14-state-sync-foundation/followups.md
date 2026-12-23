# State sync stages 0-2: inputs for the stage-3 plan

What the execution of `2026-10-14-state-sync-foundation.md` (stages 0-2) left for the next plan, from
the task reviews, the stage gate and the final whole-branch review (2026-10-15). Issue ids refer to
`docs/state-sync-audit-2026-10.md`.

## Recommended first

- **Fix Q13 before the seam work** — DONE: 69939c45c0 (pollDifference) and 95dfbca87a (notification extension). (owner decision: an exception to "refactor first, then fix").
  `pollDifference` can drop its own result through `deliverOn` reordering and wedge the operation
  queue until relaunch; the analysis is `docs/superpowers/reports/2026-10-15-state-sync-q13-poll-result-loss.md`.
  Option (a): let `start(next:)` hop with `queue.async` instead of the trailing `deliverOn`, at both
  `AccountStateManager.swift:915` (pollDifference) and `:1487` (standalonePollDifference) (lines at
  2a9a090588). Until it is fixed, any harness test that launches a poll can stall at ~1/5000 polls
  (boundary 2), and such a stall will look like a seam regression. After the fix, re-run the
  in-process stress loop on flow 3 and on a difference-replaying test, and flip the Q13 pin.
  Boundary 2 and the extension variant have no deterministic pin yet: pinning them needs a gate
  between the two `deliverOn` blocks on the manager queue, which `ScriptedServer.answerBeforeCallerContinues`
  cannot express.

## Harness and pins (stage-3 Task 0)

- Pin in-batch pts/qts ordering (a batch `[pts 102, pts 101]` with local 100 is applied in order): the
  sort now lives only in `ptsUpdates()`/`qtsUpdates()` (`UpdateGroup.swift`). DONE: `fbfe8c4eb5` (follow-up plan C2).
- Pin that an own-presence-only pushed batch still queues a `processEvents` operation
  (`AccountFinalStateEvents.delayNotificatonsUntil` / `updatedMaxMessageId` are kept only as `isEmpty`
  terms) before seam 7 rewrites the events init. DONE: `fbfe8c4eb5` (follow-up plan C2).
- Pin the qts acknowledgement: `shouldKeepOnlinePresence` true plus an applied qts sends exactly one
  `messages.receivedQueue`. DONE: `fbfe8c4eb5` (follow-up plan C2).
- Q12 test: also assert the barrier is still empty after the FIRST push (today only "two pushes
  unblock"). Moot since b7fde4f7b8, which involves no push; covered by
  `testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and
  `testUpdateForChannelWithoutStateInDifferenceResetsChannel` (found by the follow-up plan's check).
- C2 test: assert the `channels.getMessages` payload, so "fetched then dropped" is not confusable with
  "answer not parsed" (the C2 fix will flip the assertion to "stored"). Already done:
  `ChannelSyncCharacterizationTests.testViewPollStoresFetchedReplyTarget` and its standalone-poll, channel-reset and
  synchronous-reset variants assert it (found by the follow-up plan's check).
- Flow 3 pins only Q1's isUpdating/significant parts; the Q1 fix adds the dropped-events assertion. Already done:
  `DifferenceCharacterizationTests.testDifferenceTooLongAfterASliceDeliversTheSliceEvents` (found by the follow-up
  plan's check).
- `StateSyncFixture.close()` removes the directory even when the Postbox is still retained; make it
  fail on retention unless a test opts out (the Q13 pin and held-request tests). DONE: `7a2d9c289f` (follow-up plan C1):
  `StateSyncTestCase.tearDown` fails a test whose Postbox outlives `close()` unless it sets
  `retainedPostboxAtCloseReason`.
- `StateSyncFixture.makeStateManager`'s doc still cites `Account.swift:1914-1925`. DONE: `7a2d9c289f` (follow-up plan C1;
  the fixture cites symbols now).

## Design decisions the stage-3 plan must make up front

- Q14 is solved (differenceTooLong plan, 91687f2897..43be6ba785): every regular-chat fill confirms stored messages before deleting (the reset did too until 2026-10-24, when the owner ruled that it deletes its ghost tail without asking and the chat-list fill leaves it; handoff section 6e); `pts_total_limit` comes from app config. Any optimization that changes the fills must keep the confirmation and the never-give-up rule.
- `AccountStateManager.Impl` is a `private final class` (AccountStateManager.swift:161): the planned
  `AccountStateManager+<Kind>.swift` runner extensions in other files cannot see it.
- `Sync/UpdateInterpreter.swift` holds free functions today; the spec's `UpdateInterpreter` struct
  joins them there. `SyncChannelRecovery.swift` is extracted from the tail of
  `finalStateWithUpdatesAndServerTime`.
- `pollChannelOnce` is called directly by the C2 test: keep it internal and callable.
- `AccountStateManager.gapWaitTimeout` is a mutable internal static; stage 4's `gapWait` operation can
  take it as an init parameter with default 2.0 instead. DONE: `c4a7a5c594` (stage 4 Q2).

## Parked review findings from the stage-7 fixes (2026-10-15)

Raised by the group reviews and the final review of the fix plan
(`docs/superpowers/plans/2026-10-15-state-sync-fixes.md`); none affects behaviour today, each was
parked with a stage that owns it.

- **Q4 delivery order (stage 4).** The batch's events are queued before the forced poll's
  `replaceOperations`, so they run after the poll, and after the poll's own events when a
  `pollCompletion` barrier is queued (an older call state can arrive after a newer one). Only a barrier
  test shows the order: queue a `pollStateUpdateCompletion` before the push and assert it completes
  before the batch's notification. Pinned as it is today: `e28b87763f` (follow-up plan C5); the order itself
  stays stage 4's. Ruled preserved by stage 4 (plan ruling 5; pinned by `e28b87763f`); it moves to the optimization
  task.
- **Q9 window (stage 3/4).** G1 and Q1 reach the channel-reset context more often. Wanted test: two
  polls queued while one context is pending; assert one replay and one event batch per channel.
  AUTH_KEY_DUPLICATED with a pending context never clears `isUpdating` (the context's resets retry on a
  dead key). The test is in: `e28b87763f` (follow-up plan C5); the AUTH_KEY_DUPLICATED half stays open.
- **`DifferenceOutcome` (stage 3).** Keep `finishPollCycle` the single end of a cycle and make the
  mismatch / replay-rejected / bootstrap branch (the only one that re-polls without ending) a case of
  the outcome enum, so "every chain ends" is a property of the type.
- **R2 (stage 3).** `branch()` passes `[]` for three init parameters it no longer needs.
- **G1 tests** cover two of the seven `requestChannelPoll` sites (all seven share the helper) and have
  no dedup test (an explicitly polled channel plus an unknown-state update gives one request). DONE: `ac7a3b667b` (follow-up plan C3) pins
  the other five sites and the dedup; `38e396a24e` (B5) made `updatePinnedForumTopics` poll without the
  container's chats and pins that; `915ef5d5e6` (its fix round) loads the peer through the snapshot's load-only
  peers, not `Api.Update.peerIds` (which the replay's verification also checks).
- **G2 edge cases, unpinned.** A container overlapping the local seq (`seqStart <= local < seq`) or with
  `seqStart == 0` is treated as a hole: one safe getDifference where the protocol says ignore. Pinned as
  holes: `2fbd5dd626` (follow-up plan C4); ignoring them as the protocol says stays open.
- **Tests that pin the shape, not the path.** The Q13-extension test pins the operator chain, not
  `standalonePollDifference`; `StoryUpdateEventTests` times out rather than naming a lost push;
  `ForumHistoryFillTests` covers forums, not monoforums (same code arm). `StoryUpdateEventTests` now names the lost
  push (`a0aefd1aba`, C6) and monoforums have their own fill test (`3cb0869baf`, C7); the Q13-extension test still pins
  the operator chain (pinning `standalonePollDifference` needs a production hook).

## Parked review findings from the differenceTooLong work (2026-10-15)

- **Deletion events.** Confirmation deletions (reset ghost tail, chat-list fill, history fills) change storage exactly as a received deletion does but do not emit the replay's deletion events (`messagesRemovedContext`, `deletedMessagesPipe`; one app consumer: `ChatListSearchListPaneNode`). Decide whether to forward the ids that `applyStoredMessageConfirmation` returns. DONE: `5389d7b076` (follow-up plan B3, owner decision D1): the same events as a received deletion, the pipe once the deleting transaction has committed.
- **Held-answer race residuals (fills with candidates only).** An answer message never stored locally and deleted by an update during the confirmation is stored again; `stableVersion` cannot tell a server write from a local attribute write, so a locally touched answer message keeps its possibly stale content; each stored answer message is rendered twice on the candidate path. The first part DONE (owner decision D2): no history fill (`9e8abcba70`, A2), account reset or chat-list fill (`eb8e20865f`, B4) stores a message deleted in the last 5 minutes, and an answer older than that record is fetched again instead of stored; a stale reset or chat-list fill keeps its confirmation's results and restarts with a growing delay (1 s doubling to 60 s) (`689dd6de8e`), and a stale history fill keeps its confirmation's results too (`9720d6cc2e`); the `stableVersion` and double-render parts stay open.
- **Min-user merge.** If a fill's answer carried a full user and the confirmation a min copy of the same user, the merged peers keep the min copy (unlikely for private chats and basic groups). DONE: `98b2b958e1` (follow-up plan A3, owner decision D3; channels and communities too, by decision).
- **Bounded tag read limits.** `messageIndicesWithTag` can miss a tagged message whose date is out of order with its stored neighbours (imported history); it is then left unconfirmed, never deleted. Its fallback reads the chat's whole tag index (keys only) for such chats.
- **Costs.** Up to 200 message renders per fill for candidate versions (only when candidates exist); the reset and the chat-list fill confirm every ghost-tail candidate before their transaction (no 200 cap). The second part is moot since 2026-10-24: the reset deletes its ghost tail without asking, the chat-list fill leaves it.
- **Not cancellable.** A reset waiting out its backoff keeps running after its account is torn down (pre-existing shape, widened by RB): hold it in a `MetaDisposable` (stage 3). DONE: `0c206d6ee5` (follow-up plan B2).
- **Fill request gives up** after its first error (`maxRetries: 0`, audit Q15): owner's no-give-up rule. DONE: `a5383365e4` (follow-up plan A1, owner decision D4): a definite answer closes nothing and is logged, and a fill stuck on a genuinely transient error retries for the session; `fb9720f8e5` (A1's fix round) made a `TL_` parse error definite and disposes pending fills at teardown.
- **Test gaps.** The `.download` (preload) confirmation path is untested (harness worker sessions never answer); the channel deletion path is not told apart from plain deletion in tests. DONE: `ffc93e6bd1` (C9, the `.download` path) and `50725946d4` (C8, the channel deletion path).
- **Postbox quirk.** `Transaction.getHole(containing:)` does not check the hole's lower bound (returns the next hole up). DONE: `1063ed2c33` (follow-up plan A4); it also found that the index misses a hole ending exactly at the id (its range query excludes the start key), so the wrapper asks it from `id - 1`; the hole index's own `containing` keeps "the first hole whose upper bound is strictly above the id", documented and pinned.
- **Archived dialogs cleared elsewhere.** On a `.general` chat-list page, folder (archive) dialogs land only in
  `peerGroupIds` and their `top_message` is not merged into `topMessageIds` (`FetchChatList.swift` ~:374-388), so an
  archived dialog that comes back with `top_message == 0` gets no ghost-tail candidates and can keep its stale preview
  until the archive's `.group` page is fetched (the reset always adds that chat-list hole). A safe fix is a pair: merge
  the folder `topMessageIds` and loop over `chatPeerIds` plus `peerGroupIds` in `storedCloudMessagesAboveTopMessages`,
  with a reset test for an archived top-0 dialog; looping without the merge would treat archived dialogs whose top
  failed to parse as top 0. DONE: `b21e10b0b3` (follow-up plan B1).
- **Partial close through a direct caller.** Direct callers of `fetchMessageHistoryHole` (`SparseMessageList`, `ChatHistoryPreloadManager`) do not continue a partial close themselves: `SparseMessageList` takes its whole requested range as loaded from `result.ids` regardless of `removedIndices`, and the preload manager starts each entry once. Neither shows a stale message; the leftover Postbox hole is picked up by the view's hole manager when the view opens, so do not read the sparse list's loaded range as the hole's.
- **Cosmetic.** The reset and the chat-list fill have two shapes of the "read candidates, confirm" step; the log line formats run even with logging off; a string-typed `pts_total_limit` counts as absent. The first two DONE: `b70409efb2` (D4, one helper for both) and `c94962f0d1` (D5); the string-typed `pts_total_limit` stays open.

- **A large clear evicts the deletion record (known limit, 2026-10-16).** A timestamp-less `clearHistory` records
  every removed id (`MessageHistoryTable`), and `RecentlyDeletedMessages` holds 10 000 ids FIFO, so clearing a chat
  with more stored messages pushes other chats' recent deletions out; for the rest of their 5 minutes those chats fall
  back to the pre-record behaviour. Recording one range instead was rejected: the server clear is bounded by
  `deleteHistory(max_id:)`, so `1 ... Int32.max - 1` would hide messages posted after the clear, and the record never
  widens an entry. A bounded `1 ... highest removed id` range for a whole-chat clear would be safe under the same
  "every local Cloud deletion is a server verdict" assumption; not done.

## Dead code left after stage 1

- `ContactSyncManager.addIsContactUpdates` and its `.updateIsContact` operation (unreachable once the
  `isContact` chain was cut at `Account.swift`). DONE: `ef25ef7617` (follow-up plan D1).
- `HoleFromPreviousState.validateChannelPts` (write-only). DONE: `29cecdaf91` (follow-up plan D2).
- `let channelPts: Int32 = pts` aliases in `Sync/ChannelPolling.swift` (2 sites). DONE: `54a871c76e` (follow-up plan D3).
- The `collect(groups, 2.0)` payload (stage 4 `gapWait`) and `standalonePollDifference`'s unused tuple
  elements (stage 3 `DifferenceOutcome`). DONE: `c4a7a5c594` (stage 4 Q2: a payload-less `gapWait`); the tuple
  elements were already gone in stage 3: `56f93f53ca` (stage 3 O2).

## Verification limits

- A Telegram-Mac build (`swift build` of TelegramCore's package) does not resolve in this repository
  (it expects Telegram-Mac's checkout layout); public API was checked by diffing public declarations
  instead (12,736 identical).

## Parked from stage 3 (2026-10-16)

Stage 3 (typed seams, `UpdateInterpreter`) is complete at `162509cba2`: TelegramCore 510, Postbox 209, app build green,
20 consecutive full-suite runs green at `c8f03248d4` and three more at `162509cba2`, public declarations identical. Left for
the stage-6 docs pass (wording only):

- `DifferenceCharacterizationTests.testStateChangedDuringGetDifferenceAppliesNothingAndPollsAgainFromTheNewState` says "no
  backoff" but pins only the same-cycle re-poll from the new state: its 5 s wait would pass a shorter backoff, and the
  restart arm's `insertProcessEvents(currentEvents)` is not exercised (events are empty on a first poll). Soften the wording
  (or add a tight time bound and a slice before the mismatch). The mismatch log line is not asserted: the harness cannot
  observe the log.
- `applyWalletTransferUpdate`'s doc omits that the replay also drops an `updateSentWalletTransaction` with an empty `msgHash`.
- `UpdateInterpreter+Channels.swift`'s family doc says `updateReadChannelInbox`'s pts "is not checked"; it is not checked
  there, but it reaches `resetIncomingReadState(pts:)` at replay ("not checked here").
- The `handleResult` comment mixes "three outcomes" with "the only arm" (grammar).
- `SyncChannelRecovery.swift` carries imports it does not use (the S3 page asked for them); the family files'
  import blocks are mostly unused too.

## Parked from stage 4 (2026-10-16)

Stage 4 (operation queue and collaborators) is complete at `91d771782b`: TelegramCore 530, Postbox 209, app build green,
20 consecutive full-suite runs green at `05869707ef` (529) and 20 more at `03fee4886b` (530), public declarations
identical; each of the 20 new unit tests was seen failing under a scratch break of the rule it pins.

- Spec 3.2 deviation: the hub's three `modify…` methods (`AccountStateEventHub.swift` ~`:439/450/461`) and its six
  subscription generators (~`:393/475/502/529/556/583`) also always run inline (reached only through `impl.with` /
  `impl.signalWith`, already on the queue); not converted: no harness pin, and the outer class could gain an off-queue
  caller.
- `currentIsUpdatingValue` is internal since N1 (so `+FetchDifference.swift` can set it true); its single writer of
  `false` is protected only by its doc. A `beginPollCycle()` in the main file plus `private(set)` would make it a type
  property (stage 6 or the optimization task).
- Commit messages kept as drafted although inexact on the executed tree: N1 `5ec13a1356` ("the types their declarations
  name": none needed widening); N2 `f77e7a63a7` ("the prologue's currentValidityMarker" is passed to no runner; "the
  collect body, the only code that named it": the typealias is in `+BatchUpdates` and `+GapWait`; "the hops are the
  ingress ones and the result deliveries" omits `addOperation`'s inline hop, removed by N3).
- Stage-6 wording: `AccountStateEventHubTests`' doc "a page nobody follows reaches nobody" is pinned only indirectly
  (`values.count == 3`); `testGapWaitDefaultsToTwoSeconds`' doc claims more than it asserts;
  `AccountStateEventHub.swift:31-32` "before the move" is history wording; `DifferenceOutcome.swift:3-4` names where the
  poll lives (research-notes "Remaining" 5); the 8 runner files carry the import block of `AccountStateManager.swift`,
  mostly unused (as stage 3's family files); `removeFinishedPoll`'s doc (`AccountStateManager.swift:556`, "as every
  completion on such a mismatch") has lost its verb.

## Parked from stage 5 (2026-10-16)

Stage 5 (replay phases, spec section 4) is complete at `866500fa01`: TelegramCore 546, Postbox 209, app build green,
20 consecutive full-suite runs green at `6843ce1736` (546), public declarations identical (11,561); each of the 16 new
unit tests was seen failing under a scratch break of the rule it pins, and the fix round killed every surviving
variant except the two below.

- Unpinned by design: `ReplayRejection.verify` reads no state before the missing-peer check (the test sees only the
  returned value; renamed `testMissingPeersAreReportedOverAMovedAccountState`), and with both the account check and a
  channel check failing every channel is still checked and logged (design ruling 7; logs only).
- **Release compilation:** the drafting checker ran a `-Osize` SIL pass on the final tree (exit 0; SimplifyCFG is in
  it); IRGen/LLVM and a release `Make.py build` were not run. Run a release build before a merge (CLAUDE.md, "Swift 6.4:
  SimplifyCFG crash in release builds only").
  DONE 2026-10-17 on the merged tree: see "Parked from stage 6", the merge entry.
- `walletStoreMessage` (`TelegramEngine/Wallet/WalletPendingTransferMessages.swift:21`, outside the replay) rebuilds a
  `StoreMessage` with the same fields as `StoreMessage(updating:attributes:tags:)` (design 10.4).
- `ReplayRejection` is not passed up through `FinalStateReplayer.applyReplay` (design 10.1): a candidate for the
  optimization task, if a caller should act on the reason.
- The fix round (`866500fa01`) corrected seven comments whose exact text `design.md` fixed (sections 1.2, 1.5, 1.6, 1.7,
  4); `design.md` is kept as the architect wrote it, so those comments differ from it.
- Stage-6 wording: `PinnedForumTopicsPeerTests.swift:16`, `:51` still name `verifyTransaction`; the
  `.UpdateAttachMenuBots` comment line in the dispatcher is over 120 columns (as at the base); the two `@escaping`
  parameters of `applyUpdatePeer`/`applyUpdateCachedPeerData` are not needed by their bodies (harmless); design 9.3 says
  `applyReplay` has six callers (five call sites); the task pages' "What each pins" tables (`task-P1.md`, `task-B1.md`)
  describe the tests as drafted, before the fix round strengthened them.
- Re-review leftovers (fix round `a118ed1f1f`/`866500fa01`): `ReplayPrepassTests` test 2's re-dated data covers
  `recordPeerActivityTimestamp`'s "a lower value does not lower it" but no longer its raise, so a "first value wins"
  mutant survives (the helper has no test of its own); incoming 9 at +2, stored 10 at +3, incoming 11 at +1 would kill
  first-wins, last-wins and the flip (the expected not-stored ids change with it). `finalize()`'s doc
  (`StateReplay.swift:564`): "work the replay starts inside its transaction that runs on another queue" can be read as
  the transaction running elsewhere; say "work that the replay starts inside its transaction and that runs on another
  queue".

## Parked from stage 6 (2026-10-17)

Stage 6 (documentation) is complete: `docs/state-sync.md` is the living map, CLAUDE.md has an "Account state sync
(TelegramCore)" section after "Project Structure", and the wording parked by stages 3-5 is done. TelegramCore 546,
app build green; Sources changed in comment lines only.

- **Merging master: done (2026-10-17, with the owner's go-ahead).** Master `c3fcf41452` (98 commits past the fork point
  `171825ce49`) is merged in `2723861064`, a merge commit. The one conflict (modify/delete of
  `AccountStateManagementUtils.swift`) keeps the deletion; master's `868c10a93c` (`updateReadFeed` behind
  `TELEGRAM_NEWS_FEED_API`) and `ed476ab8b5` (no read state for a non-member channel) are re-applied in `Sync/`, as its
  message lists. `75ed6c6d1f` pins the hand-applied skip (`NonMemberChannelReplayTests`, mutation-checked), `843c401875`
  is the map wording the merge review asked for. Verified: TelegramCoreTests 624/0, PostboxTests 222/0, debug app build
  green, `release_sim_arm64` app build green; and the same app build with release_arm64's Swift features
  (`swift.opt_uses_wmo`, `swift.opt_uses_osize`: `-Osize -whole-module-optimization`, confirmed on TelegramCore's
  compile with `aquery`) green, no SimplifyCFG crash. A review of the resolution (`git show --remerge-diff 2723861064`)
  found nothing blocking. Master's own comment above `cloudReadInboxMarks`'s call ("the way the replay below judges it")
  is kept verbatim; the map states the exact rule (the prepass judges by the batch's final peers, the replay by the
  stored peer when the operation comes up).
- `PushOrderingPinTests`' two method names and one assertion message still say `processEvents` (test code, not
  comments, so the comment-only stage left them).
- Unused imports stay (stage 3's `SyncChannelRecovery.swift` and family files, stage 4's runner files): a code
  change, harmless.
- Candidate for the optimization task (unverified against the server): `_internal_clearAuthorHistory`
  (`DeleteMessagesInteractively.swift`) sends the channel-only `channels.deleteParticipantHistory` and feeds its
  `affectedHistory` pts to the **common** sequence as `.updatePts`; `messages.deleteTopicHistory`
  (`ManagedCloudChatRemoveMessagesOperations.swift`) has the same shape and also serves channel forums. If those pts are
  the channel's, the common sequence sees a foreign pts (a skip when lower; a hole, a 2 s gap wait and a getDifference
  when higher) and the channel's pts does not advance.
