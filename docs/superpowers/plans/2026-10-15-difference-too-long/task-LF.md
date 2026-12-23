# Task LF: the chat-list hole fill confirms its ghost tail and invalidates moved channels

Area B. Applies after RS, RB, RC, RG (area A) and before the F tasks. Machine-readable edits:
`tasks-B.json`, id `LF`.

**Depends on:**
- CONF (`confirmStoredMessages`, `applyStoredMessageConfirmation`);
- RG: `storedCloudMessagesAboveTopMessages(transaction:fetchedChats:)`, the ghost-tail rule the reset and this
  fill share, which RG appends to CONF's `StoredMessageConfirmation.swift`, and the Postbox API it reads with,
  `Transaction.messageIdsInRange`. This task calls the rule and does not define it.

LF edits only `Holes.swift` and adds its test file, so `apply_task.py <root> LF --check` applies on any tree that
has HEAD's `fetchChatListHole`; it compiles only after CONF and RG.

## Goal

A chat-list hole fill, the way chats beyond the reset's top 100 get their top message, must:
1. remove stored messages above a fetched dialog's top message that the server no longer has. This is the
   ghost tail, handled exactly as the reset handles it (spec section 3.3): the same candidate rule, the same
   confirmation, applied at the same point of the transaction;
2. raise a channel's `invalidatedPts` when the page moves its pts (spec section 3.4).

## Today

- `fetchChatListHole` (`Sources/State/Holes.swift:1290-1399`) stores each dialog's top message with
  `.UpperHistoryBlock` (`:1320`). That removes the hole from the top message upward
  (`Postbox.swift:2204-2219`) but deletes nothing above it. A stored message with a higher id stays visible
  and becomes the chat-list preview, even when it was deleted during a gap.
- A channel's pts is moved with `current.withUpdatedPts(pts)` only (`:1371-1377`). `invalidatedPts` is never
  raised, so the channel's own revalidation (`HistoryViewStateValidation.swift:37-62`) never runs for what
  was stored before the page.
- What `fetchChatList` (`Sources/State/FetchChatList.swift:240`) returns:
  - `topMessageIds` only for dialogs with `top_message != 0` (`:142-146`);
  - the archive dialogs it also fetches (`:374-387`) add to `storeMessages` but not to `topMessageIds`;
  - `peers`, the page's chats and users, which `fetchChatList` does not store; the fill's transaction does.
- The initial root hole has a `Namespaces.Peer.Empty` index. `fetchChatList` then asks from the top
  (`:252`) and also sends `messages.getPinnedDialogs` (`:265`). `getDialogs` and `getPinnedDialogs` run
  in parallel (`combineLatest`).

## Design

- **Candidates: the shared rule** (controller ruling 2), `storedCloudMessagesAboveTopMessages` from RG. A chat's
  top is the higher of `topMessageIds[peer]` and the highest Cloud id the page stores for it, so archived dialogs
  are covered too; a dialog with top 0 has no candidates; the candidates are the stored Cloud ids above the top
  (private chats, basic groups, channels), read by id in pages of 1000, with their `stableVersion`. The draft of
  this task defined the function; it moved to RG so the reset could call the same one (it reads with
  `messageIdsInRange`, which RG adds, so it cannot live in CONF).
- **Order.** After `fetchChatList` answers:
  1. a read transaction collects the candidates;
  2. with candidates, `confirmStoredMessages(…, source: .network(network), ids:, knownPeers: fetchedChats.peers)`
     runs; with none, the normal case, nothing is requested;
  3. the existing write transaction runs.
- **`knownPeers`** (controller ruling 1): a channel's request carries the page's own access hash. The page's
  peers are stored only by step 3, so the stored hash can be older; the stored peer is the fallback.
  `CHANNEL_PRIVATE`/`CHANNEL_INVALID` leave that channel's candidates untouched and the page is still stored;
  every other error is retried until it succeeds.
- **Apply point: after both `addMessages` calls (the page's top messages and the reply targets) and before
  `resetIncomingReadStates`**, the same point as the reset (RG moved its apply here). A candidate either store
  rewrote has a new version and is left alone, so the newer write wins; the read state reset then sees the final
  set of messages. Holes are the same at either point: the top messages are never candidates, and `.Random`
  re-stores and deletions do not touch holes.
- **Shape.** The step is added between `fetchChatList` and the existing `mapToSignal`. The new step returns
  a local tuple typealias `FetchedChatsWithGhostTail?`. The existing closure body keeps its indentation;
  only its head changes (`fetched` instead of `fetchedChats`, plus one `let fetchedChats =
  fetched.fetchedChats`).
  - Rejected: nesting the whole body one level deeper, which re-indents about 90 lines for no behaviour.
- **`invalidatedPts`.** A channel with stored state whose pts the page changes is written as
  `current.withUpdatedPts(pts).withUpdatedInvalidatedPts(pts)`. That is the value
  `channelDifferenceTooLong` gives (`StateReplay.swift:1181-1185`).
  - A channel whose pts is equal is not written at all. Today it is rewritten with an identical value.
  - A channel with no stored state keeps today's `ChannelState(pts:, invalidatedPts: nil, …)`. It has no
    stored pts to have moved from. Note: `SyncResolve.swift:959` uses `invalidatedPts: pts` for a fresh
    state, so area A's RS should make the same choice as here.
  - Rejected: raising on every page. That would revalidate every channel on every chat-list page.
- **`dialogsNotModified`** (`fetchChatList` → nil): unchanged, the hole is removed.

## Edits

1. `Holes.swift`, inside `fetchChatListHole`, the anchor is HEAD `:1298-1305`: from
   `    return fetchChatList(…limit: 100)` through the end of the `guard let fetchedChats = fetchedChats else
   { … |> ignoreValues }` block.
   - Replaced by the `FetchedChatsWithGhostTail` typealias, the `fetchChatList` call, and a `mapToSignal`
     that reads the candidates (`storedCloudMessagesAboveTopMessages`) and confirms them
     (`confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), ids:
     candidates.ids, knownPeers: fetchedChats.peers)`).
   - Then the existing guard, now on `fetched`, followed by `let fetchedChats = fetched.fetchedChats`.
   - The following line (`return withResolvedAssociatedMessages(…`) is untouched.
2. `Holes.swift`, the anchor is HEAD `:1320-1322`: the two `addMessages` lines and
   `transaction.resetIncomingReadStates(fetchedChats.readStates)`. Between them it inserts
   `if let ghostTail = fetched.ghostTail { applyStoredMessageConfirmation(…); Logger.shared.log("State", …) }`.
3. `Holes.swift`, the anchor is HEAD `:1371-1373`: the `channelStates` loop head and its
   `withUpdatedPts` line. That line becomes
   `if current.pts != pts { setPeerChatState(…withUpdatedPts(pts).withUpdatedInvalidatedPts(pts)) }`.
4. The new test file `submodules/TelegramCore/Tests/StateSync/ChatListHoleFillTests.swift`.

Every Holes.swift anchor is inside `fetchChatListHole` and occurs once in the file. The same text in
`ResetState.swift` is a different file. (The draft's first edit, which appended the candidate function to
`StoredMessageConfirmation.swift`, is gone: RG appends it.)

## Tests

The new file `Tests/StateSync/ChatListHoleFillTests.swift` (full code in `tasks-B.json`,
`LF.newTestFiles[0]`). It calls `fetchChatListHole` directly on the root list's initial hole (an
`Empty`-peer index), after `seedAccount`, because `fetchChatList` waits for an authorized state.
- `scriptPage` answers `getDialogs` with the given dialogs and `getPinnedDialogs` with nothing.
- `fillRootHole` waits for completion.
- `requestsAfterThePage` checks that the first two requests are the page's own two, in either order, and
  returns the rest.

| Test | Before LF prod | After |
|---|---|---|
| `testPrivateChatGhostTailIsConfirmedDeletedAndRefreshed`: stored 10, 11, 12; dialog top 10; `getMessages` returns only 11 (text "fresh") | RED | one `messages.getMessages([11, 12])`; 12 deleted; 11 has "fresh"; 10 stored by the page ("text") |
| `testChannelGhostTailIsConfirmedWithChannelsGetMessages`: channel 300 stored 20, 21 with access hash 1; the page carries the channel with hash 2; dialog top 20 | RED | one `channels.getMessages(inputChannel(300, hash 2), [21])`: the page's hash, not the stored one; 21 deleted; 20 kept |
| `testNoMessageAboveTheTopSendsNoGetMessages` (control) | green | green: no request after the page |
| `testChannelWhosePtsMovesGetsInvalidatedPtsRaised`: stored pts 50, dialog pts 70 | RED | pts 70, `invalidatedPts` 70 |
| `testChannelWhosePtsDidNotMoveIsLeftAlone` (control): stored pts 70, dialog pts 70 | green | green: pts 70, `invalidatedPts` nil |

**Expected RED** (tests applied, LF production not; the file compiles because it uses no new symbol):
- `testPrivateChatGhostTailIsConfirmedDeletedAndRefreshed`:
  - `XCTAssertEqual failed: ("[]") is not equal to ("["messages.getMessages"]")`;
  - `XCTAssertEqual failed: ("nil") is not equal to ("Optional(… bytes)")` (payload);
  - `XCTAssertEqual failed: ("Optional("stale")") is not equal to ("Optional("fresh")")`;
  - `XCTAssertNil failed` for message 12.
- `testChannelGhostTailIsConfirmedWithChannelsGetMessages`:
  - `XCTAssertEqual failed: ("[]") is not equal to ("["channels.getMessages"]")`;
  - the payload assertion fails ("the page's access hash, not the stored 1");
  - `XCTAssertNil failed` for message 21.
- `testChannelWhosePtsMovesGetsInvalidatedPtsRaised`:
  `XCTAssertEqual failed: ("nil") is not equal to ("Optional(70)")`.
- The two controls pass.

After the production edits, all five pass. No existing test changes:
`ChatListForumThreadsTests` calls `resolveForumThreads` directly, and no other test drives
`fetchChatListHole`.

## Expected count

+5 tests (3 RED before the fix, 2 controls). Executed 393 → 398 in plan order.

## Risks

- **Shared rule.** The candidate rule is RG's; a change there changes this fill too. If RG's
  `messageIdsInRange` changed shape (label, or highest first), the shared function follows it in RG, not here.
- **Cost of the normal path:** one extra read transaction per chat-list page, and one id-range seek per
  dialog (about 100). With no candidates there is no request.
- **Many candidates.** A chat whose stored history above the top is long (a history cleared during a gap,
  not shown as a hole) costs one `getMessages` per 200 ids, one after another. The page is stored only
  when all have answered.
- **The confirmation never gives up**, except for a channel's definite `CHANNEL_PRIVATE`/`CHANNEL_INVALID`,
  which leaves that channel's candidates as they are. Any other permanent error stalls this page's fill until
  the fill is disposed (rule 1; see the CONF risks).
- **A dialog with `top_message == 0`** has no top and no candidates.
- **Not writing an unchanged channel state** drops a no-op `setPeerChatState`. Nothing observable depends
  on that write: it is the same value.
- Rule 4: no new queue hop. `postbox.transaction` delivers on the Postbox queue, as the existing chain
  does. Rule 5: no `[weak]` captures. TelegramCore shared with macOS: no UIKit, no new availability, no
  encoding change.

## Commit message

```
TelegramCore: chat-list hole fill confirms its ghost tail, invalidates moved channels

Stored messages above a fetched dialog's top message are confirmed with
messages.getMessages / channels.getMessages before the page is stored, by the
rule the account reset uses (storedCloudMessagesAboveTopMessages), with the
page's own access hashes for channels. The ones the server no longer has are
deleted as a received deletion would delete them; the others are refreshed,
after the page's messages are stored, as in the reset. A channel whose pts the
page moves also gets invalidatedPts raised, so its own revalidation runs.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
