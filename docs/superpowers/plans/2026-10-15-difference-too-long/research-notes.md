# differenceTooLong plan: cross-area check

Date: 2026-10-15. Base: `refactor/state-sync` at `9f61e6ca9c`. Spec:
`docs/superpowers/specs/2026-10-15-difference-too-long-design.md` (section 3 point 3 as amended: the ghost tail is
confirmed with getMessages, no watermark; sections 3, 4 and 6 as revised by the controller rulings below).

This file records the cross-area check of the twelve drafted tasks, and its re-run after the controller rulings
("Revisions" below). The check made no builds and ran no tests. It applied the plan on a scratch copy, parsed every
touched file, and read the composed code.

## Revisions (controller rulings)

1. **Confirmation source, fresh peers, per-channel definite errors** (CONF, and its callers RG, LF, F1, F2).
   - New interface: `confirmStoredMessages(accountPeerId:postbox:source: FetchMessageHistoryHoleSource, ids:,
     knownPeers: AccumulatedPeers = AccumulatedPeers())`. Both `messages.getMessages` and `channels.getMessages` go
     through `source.request(…)`. `FetchMessageHistoryHoleSource.request` (`Holes.swift:127`) is generic over the
     function tuple, so it serves both as it is; no change to it was needed.
   - A channel's `Api.InputChannel` comes from `knownPeers` first, else from the stored peer. The reset (RG) and the
     chat-list fill (LF) pass `.network(network)` and the dialogs page's `fetchedChats.peers`; the history fill (F1,
     and F2 through F1's dispatch) passes its own `source` and its answer's `parsedPeers`.
   - Errors: `CHANNEL_PRIVATE` and `CHANNEL_INVALID` from `channels.getMessages` are a definite per-channel answer.
     That channel's candidates are neither existing nor missing (left untouched), the refusal is logged, the
     channel's remaining batches are not sent, and the other requests continue. Every other error is retried until
     it succeeds (`retryRequest`; channels use `retry(retryOnError:…, maxRetries: nil)` with the same curve).
   - F1's ".download fill with candidates writes nothing and returns nil" is removed: a preload fill confirms
     through its own source.
   - Two CONF tests added: `testAChannelThatAnswersChannelPrivateOrInvalidIsLeftUntouched` and
     `testAChannelIsAskedWithTheAccessHashOfKnownPeersFirst`. LF's and RG's channel tests now page the channel with
     access hash 2 over a stored 1 and assert the request carries 2, which proves each caller passes `knownPeers`.
2. **One ghost-tail rule.** `storedCloudMessagesAboveTopMessages(transaction:fetchedChats:)`: a chat's top is the
   higher of `topMessageIds[peer]` and the highest Cloud id among `storeMessages` for that peer; a dialog with top 0
   has no candidates; candidates are the stored Cloud ids above the top, read by id with `messageIdsInRange` in
   pages of 1000.
   - **Where it lives: RG's production edits** (appended to CONF's `StoredMessageConfirmation.swift`). It cannot be
     in CONF, because it calls `messageIdsInRange`, which RG adds after CONF in plan order. LF's draft edit that
     defined it is deleted; LF calls RG's. RG's draft `resetGhostTailCandidates` is deleted.
   - **Apply point, both callers: after both `addMessages` calls (the page's top messages with `.UpperHistoryBlock`,
     then the resolved reply targets with `.Random`) and before `resetIncomingReadStates`.** RG moved from "before
     `.UpperHistoryBlock`" to LF's point. Reason: the versions were read before either store, so a candidate a store
     in the same transaction writes again (a resolved reply target, fetched after the confirmation, can carry any id)
     is left alone by the version check and the newer write wins, instead of being deleted and re-added, which would
     also remove its cached media. The top messages are never candidates, and `.Random` writes and deletions do not
     move holes, so the hole state is the same at either point. Before `resetIncomingReadStates`, so the server's
     read counts win.
3. **Spec wording** (the one tracked doc edited): section 3 point 3 gains the `knownPeers` point; section 4
   "Confirmation" now says the request retries every error until it succeeds except `CHANNEL_PRIVATE`/
   `CHANNEL_INVALID`, and that a preload (`.download`) fill confirms through its own source; section 6 gains the line
   flagging the fill's own `maxRetries: 0`. One more phrase had to change for consistency, reported rather than
   silent: section 6 "Fill → Confirmation failure: retried like the fill" now reads "retried until it succeeds
   (section 4)", because "like the fill" contradicted the new section 4.
   - Verified before the change: `Holes.swift:966-985` is `request |> retry(retryOnError: { … CHANNEL_PRIVATE … },
     delayIncrement: 0.1, maxDelay: 2.0, maxRetries: 0, onQueue: .concurrentDefaultQueue())`, then
     `map`/`catch { _ in .single(nil) }`. In `Signal_Catch.swift:160-166` the first error makes `count` 1 and
     `if let maxRetries, count >= maxRetries { subscriber.putError(error) }` fires at once (1 >= 0): the fill gives
     up on its first error.
4. **DBG cosmetic.** The row is titled "Difference limit"; the action sheet says "pts total limit" and its
   `ActionSheetTextItem` also passes `parseMarkdown: false` (the init has that flag,
   `Display/Source/ActionSheetTextItem.swift:16`). No underscore is left in Debug Settings text.

## Areas in one paragraph each

- **A: reset (RS, RB, RC, RG) and logging (LOG).**
  - RS: the reset keeps qts, date and seq, takes the pts from the differenceTooLong reply, and sends no
    `updates.getState`. The same cycle then polls again; this fixes G10 and supersedes Q1's "end the cycle".
  - RB: consecutive resets in one cycle back off through `AccountStateManager.consecutiveResetDelay` (0 s for the
    first, then 1 s doubling to 60 s), and `dialogsNotModified` retries the reset. This supersedes Q11.
  - RC: the reset raises `invalidatedPts` of each channel whose pts it moves.
  - RG: adds the only new Postbox API, `Transaction.messageIdsInRange`, and the shared ghost-tail rule
    `storedCloudMessagesAboveTopMessages`. The reset confirms the stored messages above each fetched top message
    with the page's peers as `knownPeers`, and applies the answer after both stores.
  - LOG: adds a `State` log line per getDifference answer, one per chain, and one per differenceTooLong gap
    (`DifferenceChainLog.swift`).
- **B: shared confirmation (CONF) and the chat-list fill (LF).**
  - CONF: `confirmStoredMessages` (through the caller's `source`, `knownPeers` first, per-channel definite errors)
    and `applyStoredMessageConfirmation`.
  - LF: the chat-list hole fill confirms its ghost tail by RG's rule, at the reset's apply point, and raises a moved
    channel's `invalidatedPts`.
- **C: history fills (F1, F2, F3).**
  - F1: private-chat and basic-group fills in the everywhere space confirm the stored messages their answer leaves
    out, 200 per round, through the fill's own source (preload fills included), closing the hole partially when more
    are left. Code: `HistoryFillReconciliation.swift` and `fetchMessageHistoryHole`.
  - F2: tag fills (pinned, mentions, reactions, poll votes, shared media) reconcile too.
  - F3: fixes `ManagedMessageHistoryHoles`, which never assigned `currentEntries`, so the hole revealed by a partial
    close is fetched.
- **D: limit (LIM) and debug override (DBG).**
  - LIM: `pts_total_limit` from app config (default 10000, 0 or less turns it off) goes on every getDifference, in
    the app and in the extension.
  - DBG: a DEBUG-only Debug Settings override ("Difference limit"), stored in the account's preferences (key 52).

## Composition

Root: `/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/dtl-plan/revise/root`.
It is a fresh copy of `submodules/TelegramCore`, `submodules/Postbox`, `submodules/DebugSettingsUI` and
`Telegram/NotificationService`.
Script: `/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/dtl-plan/revise/compose.sh`
(takes an `ORDER` env var for partial runs); parse script `…/revise/parse.sh` beside it.

Order applied, each task with `--tests` then `--prod`: CONF, RS, RB, RC, RG, LF, F1, F2, F3, LIM, DBG, LOG.
- **Every step printed success (ALL-OK).** RG now applies 7 production replacements (the shared rule is the 7th),
  LF 3 (its draft append is gone).
- `xcrun swiftc -parse` passed on all 26 touched Swift files: 13 production, 13 test. This checks syntax only.
- In the composed tree, `confirmStoredMessages` has exactly the callers RG (`ResetState.swift`), LF and F1
  (`Holes.swift`) and the CONF tests, all with `source:`; `storedCloudMessagesAboveTopMessages` is defined once
  (`StoredMessageConfirmation.swift`) and called by the reset and LF; `resetGhostTailCandidates` and the `.download`
  early return no longer exist.

Files later tasks edit, checked standalone:
- `StoredMessageConfirmation.swift`: CONF creates it, RG appends `storedCloudMessagesAboveTopMessages` (anchor: the
  file's last two lines, `    return deletedIds\n}\n`, unique). CONF's version does not use `messageIdsInRange`.
- `HistoryFillReconciliation.swift`: F1 creates it, F2 edits it. F1's version has exhaustive `switch space`
  statements on its own (`case .tag, .customTag`).
- `PtsTotalLimit.swift`: LIM creates it, DBG edits it. LIM's version does not mention `StateSyncDebugSettings`.

## Fixes made by the first check (before the rulings)

- **One page edit: `task-LIM.md`, Expected RED.** The page named only the 11 tests that call `assertGetDifference`
  at HEAD. In plan order, 5 more go RED on the payload line at LIM `--tests`:
  - RS: `testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts` and
    `testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`;
  - RB: `testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`,
    `testTwoDifferenceTooLongInARowResetTwiceThenFinish` and
    `testConsecutiveResetCountStartsOverAfterAPollWithoutReset`.

  They are now listed, with the total (16), so the implementer does not mistake them for regressions. The rulings
  do not change that list: no new or edited CONF, RG or LF test asserts a getDifference payload.

## Interfaces

Every use matches its definition in names, labels and types. Each consumer is ordered after its definer.

| Interface | Defined by | Used by |
|---|---|---|
| `StoredMessageConfirmation` (existing/peers/missing) | CONF | RG, LF, F1, CONF tests |
| `confirmStoredMessages(accountPeerId: PeerId, postbox: Postbox, source: FetchMessageHistoryHoleSource, ids: [MessageId], knownPeers: AccumulatedPeers = AccumulatedPeers()) -> Signal<StoredMessageConfirmation, NoError>` | CONF | RG (`.network(network)`, `knownPeers: fetchedChats.peers`), LF (same), F1 (`source`, `knownPeers: parsedPeers`; F2 through it), CONF tests (`.network(self.network)`) |
| `applyStoredMessageConfirmation(transaction:accountPeerId:mediaBox:confirmation:versions:) -> [MessageId]`, `@discardableResult` | CONF | RG (result unused), LF (logs the count), F1 (result unused); RG and LF apply after both `addMessages`, before `resetIncomingReadStates` |
| `storedCloudMessagesAboveTopMessages(transaction: Transaction, fetchedChats: FetchedChatList) -> (ids: [MessageId], versions: [MessageId: UInt32])` | RG (appended to CONF's file) | RG (`confirmResetGhostTail`), LF |
| `_internal_resetAccountState(postbox:network:accountPeerId:pts:)` | RS | AccountStateManager (both RB branches), RC's `startAccountReset` (indirectly). No other caller in TelegramCore. |
| `static var consecutiveResetDelay: (Int) -> Double`. Default: 0 for n <= 1, else `min(60, 2^(n-2))`; RB's test pins 0, 0, 1, 2, …, 32, 60, 60. | RB | RB tests |
| `currentPtsTotalLimit(transaction:) -> Int32?` | LIM (DBG adds the `#if DEBUG` override) | both pollers |
| `Transaction.messageIdsInRange(peerId:namespace:range:limit:fromUpperBound: Bool = false)` | RG, the only new Postbox API | RG's shared rule (paging 1000; LF through it), F1 (`fromUpperBound`), RG tests |

## Compile-level read of the changed regions (nothing found to fix)

- **Identifiers resolve at base** (checked, with their signatures): `AccumulatedPeers.get`, `union(with:)` and
  `init(chats:users:)`; `StoreMessage(apiMessage:accountPeerId:peerIsForum:)`; `withUpdatedAttributes`;
  `ChannelMessageStateVersionAttribute(pts:)`; `retryRequest` (`|>` form); `retry(retryOnError:delayIncrement:
  maxDelay:maxRetries:onQueue:)` (`maxRetries: nil` never gives up: `if let maxRetries, count >= maxRetries`);
  `FetchMessageHistoryHoleSource.request<T>`; `MTRpcError.errorDescription` (`String!`, so `?? ""` as in
  `Authorization.swift`; the new file imports MtProtoKit as `Holes.swift` does); `apiInputChannel`;
  `addMessageMediaResourceIdsToRemove(media:resourceIds:)`; `MediaBox.removeCachedResources(_:force:)`;
  `_internal_deleteMessages(transaction:mediaBox:ids:)`; `Transaction.deleteMessages(_:forEachMedia:)`;
  `updatePeers(transaction:accountPeerId:peers:)`; `FetchedChatList.topMessageIds`, `storeMessages` and `peers`
  (`fetchChatList` stores none of them); `Transaction.getTopPeerMessageId` (by id: the index table's top);
  `getMessageIndicesWithTag`; `ChannelState.withUpdatedInvalidatedPts`; `Atomic.swap` and `with`; `castError`;
  `delay` (it delays the subscription, so `Signal<Never>` waits); `StringCodingKey`; `PreferencesEntry.init?(_:)`;
  `engine.preferences.update(id:_:)`; two-item `engine.data.subscribe`; `ActionSheetTextItem(title:font:parseMarkdown:)`;
  `StateSyncApi.broadcastChannel(id:accessHash:title:…)`.
- **Types and shapes.** `Api.updates.Difference` cases and fields match `swift_scheme.tl`: `differenceTooLong` has
  `pts`, `differenceEmpty` has `date` and `seq`, and the slice has `intermediateState`.
  `finalState?.state.state.state.pts` type-checks: AccountReplayedFinalState → AccountFinalState →
  AccountMutableState → `AuthorizedAccountState.State`.
- **F1's hoisted block and dispatch.** It sits in `postbox.transaction { transaction -> Signal<FetchMessageHistoryHoleResult?, NoError> in`
  (Holes.swift :990 composed), so `transaction`, `source` and `parsedPeers` (`:1029` composed) resolve there.
- **Swift 6.4 shape.** No new `let` closure has a `[weak]` or `[unowned]` capture list that also captures a mutable
  local and never escapes.
  - `storeAndCloseHole` captures the `var filledRange` (:1215) but has no capture list.
  - CONF's fold closures are passed straight to `mapToSignal`/`map` and capture loop constants only.
  - `handleResult` (RB/LOG) escapes into `start(next:)`.
  - DBG's `[weak actionSheet]` closures escape.
- **TelegramCore constraints.** No UIKit or Display import, no `@available`/`#available`. New public API:
  `StateSyncDebugSettings`, `updateStateSyncDebugSettings`, `PreferencesKeys.stateSyncDebugSettings` and
  `Transaction.messageIdsInRange`. Existing encodings are untouched; key 52 is new.
- **Guards and build settings.** `PostboxImportCheck.py` exempts TelegramCore, Postbox and test paths, and
  DebugController gains no `.postbox`. TelegramCore has `#if DEBUG` precedent (NetworkTelemetry, Network,
  MultipartFetch), and DBG's tests use `#if DEBUG` on their side too.
- **Test target.** No duplicate helper or type names across the 9 new test files and the existing target.
  Extension helpers on `StateSyncTestCase` and `StateSyncFixture` do not start with `test`, so XCTest does not run
  them in every subclass.

## Expected test counts

The suite has 371 tests at `9f61e6ca9c`, which is also the count of `func test…()` in `TelegramCore/Tests`. The
deltas below come from each task's own test code: added test methods minus renamed-away ones (recomputed after the
rulings; the composed tree's `func test…()` count is 426, matching the last row).

**Compile-RED** means the task's `--tests` step makes `TelegramCoreTests` fail to build. Zero tests run, so no
assertion message exists, and the build error is the expected RED. **Assert-RED** means the target builds and the
named tests fail on assertions. The "Executed" column is the count after the task's `--prod` step. For an
assert-RED task it is also the count at its `--tests` step.

| After | Δ | Executed N tests | RED kind at `--tests` |
|---|---|---|---|
| (base) | | 371 | |
| CONF | +11 | 382 | compile (`confirmStoredMessages`, `StoredMessageConfirmation`, `applyStoredMessageConfirmation` unknown) |
| RS | +1 (flow-3 test renamed, G10 test added) | 383 | assert (the old code's held `getState` makes the RED tests wait out their timeouts, 15-30 s each) |
| RB | +3 (Q11 test renamed, 3 added) | 386 | compile (`consecutiveResetDelay` unknown) |
| RC | +1 | 387 | assert (the moved channel's `invalidatedPts` is nil) |
| RG | +6 | 393 | compile (`messageIdsInRange` unknown) |
| LF | +5 | 398 | assert |
| F1 | +10 | 408 | assert (the confirmation-error test takes about 10 s) |
| F2 | +3 | 411 | assert |
| F3 | +1 | 412 | assert (about 5-10 s) |
| LIM | +9 | 421 | assert: 16 existing tests fail on the getDifference payload (20 bytes vs 24), plus 7 of the 9 new ones |
| DBG | +5 | 426 | compile (`StateSyncDebugSettings` unknown) |
| LOG | 0 | 426 | none (no tests) |

RG changes Postbox. `run-make.sh test` covers `TelegramCoreTests` only, so run
`Make.py test --target //submodules/Postbox:PostboxTests` separately after RG.

## Cross-task interplay a reviewer must know

1. **One ghost-tail rule, two callers.** The reset and the chat-list fill both call RG's
   `storedCloudMessagesAboveTopMessages` and apply at the same point (after both stores, before the read states).
   LF therefore depends on RG's production edit, not only on its Postbox API.
2. **RG adds a Postbox read to the reset.** One `messageIdsInRange` seek per fetched chat, whenever the dialogs
   answer carries dialogs (RC's and RG's tests). It does not happen in RS/RB/PollResultLoss tests, which use empty
   `StateSyncApi.dialogs()`. Their request sequences are unchanged by RG, LF, F* and LOG, and LIM changes only their
   payload bytes.
3. **F1's partial close needs F3 to make progress in an open chat.** Between the F1 and F3 commits, a chat with more
   than 200 candidates can leave its leftover range unfetched until the view changes. Land them together, or accept
   one intermediate commit with that gap.
4. **LIM makes resets routine.** The 10000 default goes live at LIM, and every reset or fill fix is ordered before
   it. Do not reorder.
5. **RB and LOG.** The chain log survives resets, because only a final difference or the AUTH_KEY_DUPLICATED path
   ends it. `consecutiveResetCount` is reset only by a poll that needed no reset. A reset waiting out its delay
   (up to 60 s) keeps the poll at the head of the queue with `isUpdating` true, which is by design.
6. **The extension now reads the limit in a `postbox.transaction` before each getDifference.** Inside
   `retryRequest`, a retry reads it again. The `stateView |> take(1)` wait is unchanged.
7. **Deletions are not reported to `messagesRemovedContext`.** That holds for the reset's ghost tail, LF and F1. Any
   UI that listens for "deleted remotely" (for example, closing a gallery on a deleted message) does not hear about
   them.
8. **Every fill now confirms through its own source.** A `.download` (preload) fill confirms through its download
   session. `HistoryPreloadEntry` starts once, so a preload fill with more than 200 candidates closes partially and
   leaves the rest a hole (hidden, never wrong) until the chat is opened. The fill's own request still has
   `maxRetries: 0` and gives up on its first error; that is pre-existing, not changed here, and flagged to the owner
   (spec section 6). The confirmation never gives up.

## Owner rules

- **Rule 1 (never give up).** Every new request in the state path retries:
  - the reset's ghost tail, LF's ghost tail and F1's confirmation retry every error until it succeeds; the only
    non-retried answers are `CHANNEL_PRIVATE`/`CHANNEL_INVALID`, which are a definite per-channel verdict that
    leaves that channel's candidates untouched (controller ruling), not a give-up;
  - the RB backoff never stops;
  - a `dialogsNotModified` reset is retried.

  No new path gives up. The pre-existing fill request (`maxRetries: 0`) does, and is flagged.
- **Rule 2 (no reset in the extension).** Unchanged. On differenceTooLong the extension still answers `(nil, nil, false)`.
- **Rule 3 (TelegramCore shared with Telegram-Mac).** Holds. Telegram-Mac's branches may claim preference key 52;
  that cannot be checked from here.
- **Rule 4 (inline `Queue.async`/`deliverOn`).** Holds. RB adds `delay(…, queue: queue)` in front of the reset,
  then the existing `deliverOn(queue)`.
- **Rule 5 (Swift 6.4 miscompile shape).** Holds; see the compile-level read.

## Review Focus: failure modes no task's tests exercise

1. **A permanent channel error other than CHANNEL_PRIVATE/CHANNEL_INVALID still holds the caller.**
   - Resolved by the rulings: the stale access hash (the page's own hash is used first) and the two definite
     channel errors (left untouched, the other requests continue).
   - Residual, by rule 1: any other error that never clears is retried forever. For the reset that holds the poll
     at the head of the queue, "Updating…" stays on, and every update queued behind it is held (C5 class).
2. **A large ghost tail at reset.**
   - Unlike F1's 200-per-round cap, the reset and LF confirm every candidate before their transaction:
     ceil(N/200) sequential requests at the head of the queue.
   - A chat whose recent history was mass-deleted during the gap, combined with FLOOD_WAIT, holds sync for that
     whole time.
   - Tests use only a handful of candidates. F1's 250-candidate test is a fill, not a reset.
3. **What the real server answers to getDifference from the reply pts with the old date and qts.**
   - RS and G10 rely on the server accepting it. If it answers differenceTooLong again (for example, because date or
     qts is too old), each cycle resets, then waits 1, 2, … 60 s forever.
   - Only the simulator manual check with the override at 10 shows this. Watch the new `State` lines for
     "differenceTooLong: reset N in a row".
4. **Fill volume and preload after a reset.**
   - F3 lets fills chain for every open chat, channels included (more fills than today).
   - Preload fills now send a confirmation request when they find candidates, through the download session, which no
     harness test answers; a preload with more than 200 candidates closes partially and is not re-run.
   - The 20 s `completedEntries` suppression meets real views, not the harness.
5. **What users see around deletions and the extension.**
   - Cached media of ghost-tail and fill deletions is removed only through `removeCachedResources(force: true)` and
     `_internal_deleteMessages`. No test has a media fixture.
   - With the limit at 10000, the notification extension answers differenceTooLong more often and shows only the
     push text until the app runs.
   - Spec 3.3's "cached media included" holds only for private chats and basic groups. `_internal_deleteMessages`
     removes no Cloud media for channels (B's note).

## Remaining problems (listed, not fixed)

- Any permanent channel error other than `CHANNEL_PRIVATE`/`CHANNEL_INVALID` is retried forever (Review Focus 1),
  by rule 1.
- The history fill's own request keeps `maxRetries: 0` and gives up on its first error (pre-existing; flagged to the
  owner in spec section 6).
- Ghost-tail and fill deletions are not reported to `messagesRemovedContext`.
- `standalonePollDifference` gets no per-answer log line (area A's open issue).
- No harness test drives a `.download` confirmation (worker sessions never answer).
- Only `xcrun swiftc -parse` ran. No type-check, build or test run happened, as the task required. The first
  implementer build is the real compile check.
