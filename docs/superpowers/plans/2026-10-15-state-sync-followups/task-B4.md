# Task B4: the account reset and the chat-list hole fill store no message on the record of recent deletions (D2), and fetch again answers older than it

Area B (reset, chat list, deletion events). Plan order: area D, area A, then B1, B2, B3, **B4**, B5, then area C and
E1. Machine-readable edits: `tasks-B.json`, id `B4`. Controller ruling (2026-10-16): owner decision D2 applied to the
reset and the chat-list fill, with A2's answer-age bound. Needs A2 (`fetchedMessagesWithoutRecentDeletions`,
`FetchedAnswerAge`, `Transaction.wasMessageDeletedRecently`) and D4 (its text in `ResetState.swift` and
`fetchChatListHole` is what the anchors match); B1-B3 do not touch these anchors.
Apply: `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> B4 --tests`, run
TelegramCoreTests (RED below), then `... B4 --prod`, run them again (GREEN):
`bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test`.

## Goal

D2: no fill stores an answer message deleted in the last few minutes. After A2 only the history fills consult
Postbox's record. The account reset and the chat-list hole fill also store each dialog's top message
(`.UpperHistoryBlock`) and the top messages' reply targets after a network round trip, so a top message deleted while
`messages.getDialogs` or the ghost-tail confirmation was in flight came back as the chat's preview. Both now store no
message on the record, and both apply A2's answer-age bound: answers that are older than the record keeps a deletion
when the transaction runs write nothing, and the reset or the fill starts again. Nothing gives up.

## Today (after D4, A2, B1-B3)

- **The reset** (`ResetState.swift`, `_internal_resetAccountState`): `fetchChatList` → the ghost-tail confirmation
  (`confirmStoredMessagesAboveTopMessages`, D4) → `withResolvedAssociatedMessages(...) { transaction, additionalPeers,
  additionalMessages -> Void in ... }` → `|> ignoreValues`. The transaction gives every non-secret chat `.notIncluded`
  and a hole over `1 ... Int32.max - 1`, empties both chat lists, writes the peers, then
  `addMessages(fetchedChats.storeMessages, location: .UpperHistoryBlock)` and `addMessages(additionalMessages,
  location: .Random)`, applies the ghost tail, resets the read states, sets each chat's inclusion
  (`.ifHasMessagesOrOneOf`), the channel states, the pinned order and pts.
- **The chat-list fill** (`Holes.swift`, `fetchChatListHole`): the same shape (`FetchedChatsWithGhostTail`), the same
  two stores, then the page's chat-list hole is replaced and the inclusions are set.
- **`.UpperHistoryBlock`** (`PostboxImpl.addMessages`, `Postbox.swift:2252-2273`): for each peer, removes the
  `.everywhere` hole from the earliest stored id of each namespace up to `Int32.max - 1`.
- **Inclusion** `.ifHasMessagesOrOneOf(groupId:pinningIndex:minTimestamp:)`: the chat is listed while it has a stored
  message, is pinned, or has a `minTimestamp` (`minTimestampForPeerInclusion`, `UpdatePeers.swift:84-94`: the creation
  date of a group, channel or community; nil for a user).
- **Which deletions can land meanwhile.** The reset runs inside the poll cycle (`pollDifference`); a pushed update waits
  behind it (`addUpdateGroups` appends `collectUpdateGroups` behind the running operation). During a reset, deletions
  come from outside the cycle: interactive deletes (`_internal_deleteMessages`), channel polls, history validation,
  another fill's confirmation. The chat-list fill runs outside the cycle, so a pushed update's deletion lands during it
  too.
- Neither consults `wasMessageDeletedRecently`, and neither bounds the age of its answers; the ghost-tail
  confirmation retries until it succeeds.

## Design

- **Skip what is on the record.** In both transactions, A2's `fetchedMessagesWithoutRecentDeletions(transaction:
  messages:logTag:logPrefix:)` filters the dialogs' top messages before the `.UpperHistoryBlock` store and the reply
  targets before the `.Random` store. A skip is logged under "State" (`account reset, top messages: not storing [...]`).
- **What a skipped top message leaves** (the minimal correct behaviour, decided here):
  - **The hole stays over that range.** The reset has just put a hole over the chat's whole history, and without the
    top message nothing removes its upper part, so it stays `1 ... Int32.max - 1`; the chat-list fill leaves the
    chat's holes as they were. The chat's next history fill asks the server what is there now and reconciles it (the
    fill's confirmation handles the stored messages its answer leaves out).
  - **The chat-list entry** takes its index from the newest message still stored, exactly as after a received
    deletion that lands right after the top message is stored. A user chat whose only stored message was the deleted
    top leaves the list until its next message (a user has no `minTimestamp`), as it does today when a received
    deletion removes a chat's last stored message. Rejected: passing the skipped message's date as `minTimestamp` to
    keep the row; it would persist a position at a deleted message's date in the chat's inclusion, a state nothing else
    gives a user chat.
  - **Everything else in the transaction is unchanged**: read states, tag summaries (their `maxId` is the server's),
    thread infos, channel states, the pinned order, and the ghost tail (computed against the fetched top id, applied
    after both stores, so a candidate either store wrote again is still left alone).
  - **One top message per dialog.** `.UpperHistoryBlock` removes the hole above the earliest stored id of each peer and
    namespace; a page brings one top message per dialog, so skipping it leaves that chat's hole alone. (Not exact, G-B
    review: `resolveForumThreads` can add a forum topic's top message for the same chat, and its store removes the
    hole above it, as it did before B4.)
- **The answer-age bound** (controller ruling, with A2's `FetchedAnswerAge`):
  - **Timed from the first request's send**: `deferred { let fetchStartedAt = FetchedAnswerAge.now(); return
    fetchChatList(...) |> map { (fetchedChats, fetchStartedAt) } }`, carried in `FetchedAccountReset.fetchStartedAt`
    (the reset) and `FetchedChatsWithGhostTail.fetchStartedAt` (the fill). The page is several requests (getDialogs,
    getPinnedDialogs, folder pages, forum threads), and no answer of them is older than that moment. `deferred` takes
    the time at subscription, not when the signal is built (the reset's signal is built before B2's backoff).
  - **The transaction's closure returns `Bool`.** Its first statement: past the bound, it logs (`account reset: the
    answers are N s old, older than the record of recent deletions keeps one; writing nothing, fetching the chat list
    again`) and returns false before writing anything: no hole, no inclusion, no peer, no message, no ghost tail, no pts,
    and the chat-list hole stays. Otherwise it writes as before and returns true.
  - **False starts the same function again** (`_internal_resetAccountState(...)`, `fetchChatListHole(...)`): a fresh
    fetch, timed afresh, inside the same subscription, so B2's `accountResetDisposable` still cancels a reset and the
    poll cycle goes on when one attempt writes. Nothing gives up.
  - **The consecutive-reset backoff does not apply to it**: `pollDifference` counts differenceTooLong resets
    (`consecutiveResetCount`, `consecutiveResetDelay`); a stale-answer refetch is the same reset fetching again, inside
    `_internal_resetAccountState`, so it neither waits for the backoff nor advances the count. It has its own since
    the G-B fix round (next bullet).
  - **Revised in the G-B fix round (2026-10-16, review Important 2).** As first written, a stale attempt wrote nothing
    and restarted at once. The bound is timed from the page's first request, so it includes the ghost-tail
    confirmation, which is uncapped and sequential: an attempt slow for a deterministic reason (a top-0 chat with a
    long stored history on a slow link) was discarded whole and redone in full, forever; the reset never ended its
    poll cycle and the chat-list hole stayed loading. Now:
    - **A stale attempt applies its ghost-tail confirmation**, in its transaction, and nothing else.
      `applyStoredMessageConfirmation` deletes and refreshes only messages still at the version they were read at,
      so it is safe at any age, and a Cloud id the server confirmed missing cannot come back. The top messages, the
      reply targets, the chat list, the holes and the state keep waiting for an attempt within the bound, written in
      its one transaction as before. The next attempt reads its candidates against its own, fresh top messages, and
      what the stale one deleted is no longer among them, so the confirmation is not redone.
    - **Each restart in a row waits first**: `FetchedAnswerAge.staleRestartDelay(n)` for the `n`-th, 1 s doubling to
      60 s (`AccountStateManager.consecutiveResetDelay`'s curve from its second reset), counted by `staleRestarts`, a
      parameter of `_internal_resetAccountState` and `fetchChatListHole` that callers leave at 0. The wait runs inside
      the same subscription, so B2's `accountResetDisposable` (and the hole manager's disposable) still cancel it. It
      never stops.
- **Tests** delete the way each path can meet a deletion: during the reset an interactive deletion
  (`_internal_deleteMessages`; a push cannot land there), during the chat-list fill a pushed `updateDeleteMessages`.
- Rejected: storing the top message and deleting it again in the same transaction (the store removes the hole above
  it); a check after the transaction (the preview would flash); timing the reset from the moment `fetchChatList`
  answers (its earliest answer can be older than that by the rest of the page's requests).

## Edits

1. `ResetState.swift`, `FetchedAccountReset`: `let fetchStartedAt: Double`, documented.
2. `ResetState.swift`, the last doc line and the head of `_internal_resetAccountState`: a doc paragraph on D2 and the
   bound; `fetchChatList` wrapped in `deferred`, which times it and maps its answer to `(fetchedChats:,
   fetchStartedAt:)`; the first `mapToSignal` takes that tuple.
3. `ResetState.swift`: `FetchedAccountReset(chats:ghostTail:fetchStartedAt:)`.
4. `ResetState.swift`, the `withResolvedAssociatedMessages` closure header: `-> Bool`, then the age check.
5. `ResetState.swift`, the two stores: filtered, with the comment on what a skip leaves.
6. `ResetState.swift`, the closure's end: `return true`; `|> ignoreValues` becomes a `mapToSignal` that completes, or
   starts the reset again on false.
7. `Holes.swift`, `fetchChatListHole`: `FetchedChatsWithGhostTail` gains `fetchStartedAt`; `fetchChatList` wrapped in
   `deferred` as in the reset.
8. `Holes.swift`: the tuple built with `fetchStartedAt`.
9. `Holes.swift`, the closure header: `-> Bool`, then the age check.
10. `Holes.swift`, the two stores: filtered.
11. `Holes.swift`, the closure's end: `return true`; `|> ignoreValues` becomes a `mapToSignal` that completes, or
    starts the fill again on false.
12. New test file `submodules/TelegramCore/Tests/StateSync/ChatListRecentDeletionTests.swift`.

## Tests

`ChatListRecentDeletionTests` (`StateSyncTestCase`). The reset tests run the manager the way `startAccountReset` does
(spelled out, to hold or repeat requests); the fill tests drive `fetchChatListHole` directly, as
`ChatListHoleFillTests` does. The two age tests shorten `FetchedAnswerAge.maximum` to 0.2 s (restored by a teardown
block), hold the ghost-tail confirmation for 0.4 s, and restore the bound while the second page is held, so only the
first attempt is past it. Every held request is released, so C1's retention check holds.

| Test | Scenario | After the fix |
|---|---|---|
| `testResetDoesNotStoreATopMessageDeletedWhileTheDialogsWereInFlight` | User 200, stored 9 and 10. differenceTooLong; getDialogs held; 10 deleted with `_internal_deleteMessages`; the page (top 10) released. | 10 not stored; 9 kept; the chat's holes contain 10; its chat-list index is 9; pts 999 |
| `testChatListFillDoesNotStoreATopMessageAPushDeletedWhileThePageWasInFlight` | `launchIdle()`; user 200, stored 9 and 10; the root fill's getDialogs held; a pushed `updateDeleteMessages([10])` (pts 101) applied; the page (top 10) released. | 10 not stored; 9 kept; index 9; the root hole replaced |
| `testResetWhoseAnswersOutlivedTheRecordFetchesTheChatListAgain` | User 200, stored 10 (top) and 11 (ghost). The first confirmation is held past the bound. | the first attempt writes nothing (11 stored, pts 100) and a second getDialogs goes out; after it, 11 deleted, 10 kept, pts 999; two getDialogs, two getMessages |
| `testChatListFillWhoseAnswersOutlivedTheRecordFetchesThePageAgain` | User 200, stored 10 (top) and 12 (ghost). The first confirmation is held past the bound. | the first attempt writes nothing (root hole kept, 12 stored) and a second getDialogs goes out; after it, the hole is replaced and 12 deleted; two getDialogs, two getMessages |

**Expected RED** (tests applied, B4 production not; the file names only API from A2 and HEAD, so the target compiles):
- the two D2 tests fail on `XCTAssertNil` ("... stored again a top message ..."), and the reset test also on the hole
  (`contains(10)` false: `.UpperHistoryBlock` removed it) and on the index (10, not 9);
- the two age tests fail on `waitForRequest(Name.getDialogs, count: 2)` (after its 5 s: the first attempt wrote), then
  on "wrote answers older than the record" (11 or 12 deleted, pts 999), on the release of a getDialogs that is not
  held, and on the request counts (one getDialogs, one getMessages).

**G-B fix round (2026-10-16).** The two age tests now pin the revised stale branch: after the stale attempt 11 (12) is
already deleted while pts stays 100 (the root hole stays), the second attempt sends no confirmation (one getMessages
in all), and the restart asked for the first delay (`staleRestartDelay` replaced, `[1]`). The new
`testResetThatStaysSlowerThanTheRecordKeepsEachConfirmationAndBacksOff` holds the first attempt's confirmation and the
second attempt's page past the bound: three getDialogs, one getMessages, pts 999 after the third, delays asked for
`[1, 2]`, each restart's getDialogs at least its delay (0.25 s times `n`) after the release that made the attempt
stale, and the production curve 1, 2, 4 … 60 s. RED on the code before the round: 11 (12) still stored after the stale
attempt, two getMessages, no delay asked; the new test's second attempt confirms 11 again and never ends.

## Full code

Generated verbatim from `tasks-B.json`, entry `B4`; `apply_task.py` applies exactly this.

### New test file `submodules/TelegramCore/Tests/StateSync/ChatListRecentDeletionTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Owner decision D2 for the account reset (`_internal_resetAccountState`, ResetState.swift) and the chat-list
/// hole fill (`fetchChatListHole`, Holes.swift): both store each dialog's top message (`.UpperHistoryBlock`) and
/// its reply targets after a network round trip, so a top message deleted while `messages.getDialogs` or the
/// ghost-tail confirmation was in flight came back as the chat's preview. They now store no message on Postbox's
/// record of recent deletions (`Transaction.wasMessageDeletedRecently`), and answers that have grown older than
/// that record keeps a deletion (`FetchedAnswerAge`) write nothing and are fetched again.
final class ChatListRecentDeletionTests: StateSyncTestCase {
    /// The root list's first hole, at a `Namespaces.Peer.Empty` index, as the seed configuration and the reset add it.
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    /// A dialogs page: one chat with user `userId` whose top message is `topMessage`.
    private func userDialogs(_ userId: Int64, topMessage: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(userId), topMessage: topMessage)],
            messages: [StateSyncApi.privateMessage(id: topMessage, peerUserId: userId, fromUserId: userId, date: self.baseDate + topMessage, text: "top")],
            users: [StateSyncApi.user(id: userId, firstName: "U\(userId)")]
        )
    }

    private func pinnedDialogs(pts: Int32) -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: pts, qts: 5, date: self.baseDate, seq: 10))
    }

    /// The message id the chat's chat-list entry takes its index from, nil when the chat is not listed.
    private func chatListIndexMessageId(_ peerId: PeerId) -> MessageId? {
        return self.fixture.transaction { transaction -> MessageId? in
            return transaction.getPeerChatListIndex(peerId)?.1.messageIndex.id
        } ?? nil
    }

    private func rootChatListHoles() -> [ChatListHole] {
        return self.fixture.transaction { transaction -> [ChatListHole] in
            return transaction.allChatListHoles(groupId: .root)
        } ?? []
    }

    /// A fill of the root list's first hole; emits true once it completed.
    private func rootChatListHoleFill() -> Signal<Bool, NoError> {
        return fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
    }

    /// The account reset. The chat's top message (10) is deleted while messages.getDialogs is held, and the page,
    /// produced before the deletion, still names it. The reset does not store it again: the chat keeps the hole
    /// the reset put over its whole history, and its chat-list entry takes its index from 9. The deletion is an
    /// interactive one (`deleteMessagesInteractively` deletes locally with `_internal_deleteMessages`, then
    /// queues the server's): a pushed update cannot land here, because it waits behind the poll cycle the reset
    /// runs in.
    func testResetDoesNotStoreATopMessageDeletedWhileTheDialogsWereInFlight() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate + 9, authorId: user, text: "older")
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 999)))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs), "the reset did not ask for the dialogs: \(self.server.requestNames)")
        let topId = self.messageId(user, 10)
        let mediaBox = self.fixture.postbox.mediaBox
        self.fixture.transaction { transaction -> Void in
            _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: [topId])
        }
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.userDialogs(200, topMessage: 10))))
        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 999, "the reset did not complete")
        XCTAssertNil(self.fixture.message(topId), "the reset stored again a top message deleted while the dialogs were in flight")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)))
        XCTAssertTrue(self.fixture.holes(peerId: user).contains(10), "the chat's history lost its hole above the top message that was not stored")
        XCTAssertEqual(self.chatListIndexMessageId(user), self.messageId(user, 9))
    }

    /// The chat-list hole fill, which runs outside the poll cycle. A pushed `updateDeleteMessages` deletes the
    /// chat's top message (10) while messages.getDialogs is held; the page, produced before the deletion, still
    /// names it. The fill does not store it again, and the chat's chat-list entry takes its index from 9.
    func testChatListFillDoesNotStoreATopMessageAPushDeletedWhileThePageWasInFlight() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate + 9, authorId: user, text: "older")
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.launchIdle()
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 100)))

        let finished = self.fixture.observe(self.rootChatListHoleFill())

        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs), "the fill did not ask for the page: \(self.server.requestNames)")
        self.server.push(StateSyncApi.updates([
            .updateDeleteMessages(.init(messages: [10], pts: 101, ptsCount: 1))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "precondition: the push was applied")
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "precondition: the push deleted 10")
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.userDialogs(200, topMessage: 10))))
        finished.wait { $0.contains(true) }

        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "the chat-list fill stored again a top message a push deleted while the page was in flight")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)))
        XCTAssertEqual(self.chatListIndexMessageId(user), self.messageId(user, 9))
        XCTAssertFalse(self.rootChatListHoles().contains(self.rootHole), "the fill did not complete")
    }

    /// The reset's answers wait for its ghost-tail confirmation (11 above the top message 10), which retries
    /// until it succeeds. Released after `FetchedAnswerAge.maximum` (0.2 s here), they are older than the record
    /// of recent deletions keeps one: the reset writes nothing and fetches the chat list again. The second
    /// answers, young enough, are written: 11 is confirmed gone and deleted, and pts moves to 999.
    func testResetWhoseAnswersOutlivedTheRecordFetchesTheChatListAgain() {
        let defaultMaximum = FetchedAnswerAge.maximum
        self.addTeardownBlock {
            FetchedAnswerAge.maximum = defaultMaximum
        }
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "deleted during the gap")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(self.userDialogs(200, topMessage: 10)))
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 999)))
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 999)))
        self.server.on(Name.messagesGetMessages, .hold)
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        FetchedAnswerAge.maximum = 0.2
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.messagesGetMessages), "the reset did not confirm its ghost tail: \(self.server.requestNames)")
        // The confirmation outlasts the (shortened) bound.
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(self.server.release(Name.messagesGetMessages, with: .result(StateSyncApi.messages([]))))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 2), "the reset did not fetch the chat list again: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 11)), "the reset wrote answers older than the record of recent deletions")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100, "the reset wrote answers older than the record of recent deletions")
        FetchedAnswerAge.maximum = defaultMaximum
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.userDialogs(200, topMessage: 10))))
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.filter { $0 == Name.getDialogs }.count, 2, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.messagesGetMessages }.count, 2, "log: \(names)")
        XCTAssertNil(self.fixture.message(self.messageId(user, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 999)
    }

    /// The chat-list fill's answers wait for its ghost-tail confirmation (12 above the top message 10). Released
    /// after `FetchedAnswerAge.maximum` (0.2 s here), they write nothing, the hole stays, and the fill fetches the
    /// page again; the second answers are written.
    func testChatListFillWhoseAnswersOutlivedTheRecordFetchesThePageAgain() {
        let defaultMaximum = FetchedAnswerAge.maximum
        self.addTeardownBlock {
            FetchedAnswerAge.maximum = defaultMaximum
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 12, timestamp: self.baseDate + 12, authorId: user, text: "deleted")
        self.server.on(Name.getDialogs, .result(self.userDialogs(200, topMessage: 10)))
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 100)))
        self.server.on(Name.getPinnedDialogs, .result(self.pinnedDialogs(pts: 100)))
        self.server.on(Name.messagesGetMessages, .hold)
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))
        FetchedAnswerAge.maximum = 0.2

        let finished = self.fixture.observe(self.rootChatListHoleFill())

        XCTAssertTrue(self.server.waitForRequest(Name.messagesGetMessages), "the fill did not confirm its ghost tail: \(self.server.requestNames)")
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(self.server.release(Name.messagesGetMessages, with: .result(StateSyncApi.messages([]))))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 2), "the fill did not fetch the page again: \(self.server.requestNames)")
        XCTAssertTrue(self.rootChatListHoles().contains(self.rootHole), "the fill closed its hole with answers older than the record of recent deletions")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 12)), "the fill wrote answers older than the record of recent deletions")
        FetchedAnswerAge.maximum = defaultMaximum
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.userDialogs(200, topMessage: 10))))
        finished.wait { $0.contains(true) }

        let names = self.server.requestNames
        XCTAssertEqual(names.filter { $0 == Name.getDialogs }.count, 2, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.messagesGetMessages }.count, 2, "log: \(names)")
        XCTAssertFalse(self.rootChatListHoles().contains(self.rootHole))
        XCTAssertNil(self.fixture.message(self.messageId(user, 12)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
    }
}
```

### Production replacement 1 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
/// What the reset's transaction writes from the network.
private struct FetchedAccountReset {
    let chats: FetchedChatList
    let ghostTail: ConfirmedGhostTail?
}
```

New:

```swift
/// What the reset's transaction writes from the network.
private struct FetchedAccountReset {
    let chats: FetchedChatList
    let ghostTail: ConfirmedGhostTail?
    /// When the reset sent its first request (`FetchedAnswerAge.now()`): no answer it writes is older.
    let fetchStartedAt: Double
}
```

### Production replacement 2 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
/// Nothing is written until every answer is in. The caller polls again afterwards.
func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32) -> Signal<Never, NoError> {
    return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: .general, upperBound: .absoluteUpperBound(), hash: 0, limit: 100)
    |> mapToSignal { fetchedChats -> Signal<FetchedAccountReset, NoError> in
        guard let fetchedChats = fetchedChats else {
```

New:

```swift
/// Nothing is written until every answer is in. The caller polls again afterwards.
///
/// A top message or reply target deleted while the answers were in flight is not stored again (owner decision D2,
/// `fetchedMessagesWithoutRecentDeletions`). Answers older than the record of recent deletions keeps one when the
/// transaction runs (the ghost-tail confirmation retries until it succeeds) write nothing: the reset starts again
/// from the chat list (`FetchedAnswerAge`), and never gives up.
func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32) -> Signal<Never, NoError> {
    return deferred { () -> Signal<(fetchedChats: FetchedChatList?, fetchStartedAt: Double), NoError> in
        // The page is several requests; none of their answers is older than this.
        let fetchStartedAt = FetchedAnswerAge.now()
        return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: .general, upperBound: .absoluteUpperBound(), hash: 0, limit: 100)
        |> map { fetchedChats -> (fetchedChats: FetchedChatList?, fetchStartedAt: Double) in
            return (fetchedChats: fetchedChats, fetchStartedAt: fetchStartedAt)
        }
    }
    |> mapToSignal { answer -> Signal<FetchedAccountReset, NoError> in
        let fetchStartedAt = answer.fetchStartedAt
        guard let fetchedChats = answer.fetchedChats else {
```

### Production replacement 3 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
            return FetchedAccountReset(chats: fetchedChats, ghostTail: ghostTail)
```

New:

```swift
            return FetchedAccountReset(chats: fetchedChats, ghostTail: ghostTail, fetchStartedAt: fetchStartedAt)
```

### Production replacement 4 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Void in
            for peerId in transaction.chatListGetAllPeerIds() {
```

New:

```swift
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Bool in
            // Answers older than the record of recent deletions keeps one may predate a deletion it has already
            // forgotten (FetchedAnswerAge): nothing is written, and the reset starts again below.
            if FetchedAnswerAge.isTooOldToStore(answeredAt: fetched.fetchStartedAt) {
                Logger.shared.log("State", "account reset: the answers are \(Int(FetchedAnswerAge.now() - fetched.fetchStartedAt)) s old, older than the record of recent deletions keeps one; writing nothing, fetching the chat list again")
                return false
            }
            for peerId in transaction.chatListGetAllPeerIds() {
```

### Production replacement 5 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
            let _ = transaction.addMessages(fetchedChats.storeMessages, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(additionalMessages, location: .Random)
```

New:

```swift
            // A top message or reply target deleted while the answers were in flight is not stored again (owner
            // decision D2): its chat keeps the hole put over its history above, from that top message up, so the
            // chat's next history fill asks the server what is there now. Its chat-list entry takes its index from
            // the newest message still stored (it leaves the list if none is and nothing else includes it), as
            // after a deletion that lands once the top message is stored. Each dialog brings one top message, which
            // is what `.UpperHistoryBlock` removes the hole above.
            let topMessages = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "account reset, top messages")
            let _ = transaction.addMessages(topMessages, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: additionalMessages, logTag: "State", logPrefix: "account reset, reply targets"), location: .Random)
```

### Production replacement 6 in `submodules/TelegramCore/Sources/State/ResetState.swift`

Old:

```swift
                transaction.setState(currentState.changedState(AuthorizedAccountState.State(pts: pts, qts: currentInnerState.qts, date: currentInnerState.date, seq: currentInnerState.seq)))
            }
        })
        |> ignoreValues
    }
}
```

New:

```swift
                transaction.setState(currentState.changedState(AuthorizedAccountState.State(pts: pts, qts: currentInnerState.qts, date: currentInnerState.date, seq: currentInnerState.seq)))
            }
            return true
        })
        |> mapToSignal { written -> Signal<Never, NoError> in
            if written {
                return .complete()
            }
            return _internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts)
        }
    }
}
```

### Production replacement 7 in `submodules/TelegramCore/Sources/State/Holes.swift`

Old:

```swift
    // A fetched page, and what the server said about the stored messages above its dialogs' top messages.
    typealias FetchedChatsWithGhostTail = (fetchedChats: FetchedChatList, ghostTail: StoredMessageConfirmation?, ghostTailVersions: [MessageId: UInt32])
    return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: location, upperBound: hole.index, hash: 0, limit: 100)
    |> mapToSignal { fetchedChats -> Signal<FetchedChatsWithGhostTail?, NoError> in
        guard let fetchedChats = fetchedChats else {
            return .single(nil)
        }
```

New:

```swift
    // A fetched page, what the server said about the stored messages above its dialogs' top messages, and when
    // the page's first request was sent (`FetchedAnswerAge.now()`): no answer the fill writes is older.
    typealias FetchedChatsWithGhostTail = (fetchedChats: FetchedChatList, ghostTail: StoredMessageConfirmation?, ghostTailVersions: [MessageId: UInt32], fetchStartedAt: Double)
    return deferred { () -> Signal<(fetchedChats: FetchedChatList?, fetchStartedAt: Double), NoError> in
        let fetchStartedAt = FetchedAnswerAge.now()
        return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: location, upperBound: hole.index, hash: 0, limit: 100)
        |> map { fetchedChats -> (fetchedChats: FetchedChatList?, fetchStartedAt: Double) in
            return (fetchedChats: fetchedChats, fetchStartedAt: fetchStartedAt)
        }
    }
    |> mapToSignal { answer -> Signal<FetchedChatsWithGhostTail?, NoError> in
        let fetchStartedAt = answer.fetchStartedAt
        guard let fetchedChats = answer.fetchedChats else {
            return .single(nil)
        }
```

### Production replacement 8 in `submodules/TelegramCore/Sources/State/Holes.swift`

Old:

```swift
            let fetched: FetchedChatsWithGhostTail = (fetchedChats: fetchedChats, ghostTail: ghostTail?.confirmation, ghostTailVersions: ghostTail?.versions ?? [:])
```

New:

```swift
            let fetched: FetchedChatsWithGhostTail = (fetchedChats: fetchedChats, ghostTail: ghostTail?.confirmation, ghostTailVersions: ghostTail?.versions ?? [:], fetchStartedAt: fetchStartedAt)
```

### Production replacement 9 in `submodules/TelegramCore/Sources/State/Holes.swift`

Old:

```swift
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Void in
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: fetchedChats.peers.union(with: additionalPeers))
```

New:

```swift
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Bool in
            // Answers older than the record of recent deletions keeps one may predate a deletion it has already
            // forgotten (FetchedAnswerAge): nothing is written, the hole stays, and the fill starts again below.
            if FetchedAnswerAge.isTooOldToStore(answeredAt: fetched.fetchStartedAt) {
                Logger.shared.log("State", "chat list hole fill: the answers are \(Int(FetchedAnswerAge.now() - fetched.fetchStartedAt)) s old, older than the record of recent deletions keeps one; writing nothing, fetching the page again")
                return false
            }
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: fetchedChats.peers.union(with: additionalPeers))
```

### Production replacement 10 in `submodules/TelegramCore/Sources/State/Holes.swift`

Old:

```swift
            let _ = transaction.addMessages(fetchedChats.storeMessages, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(additionalMessages, location: .Random)
```

New:

```swift
            // A top message or reply target deleted while the answers were in flight is not stored again (owner
            // decision D2): its chat's holes stay as they are, from that top message up, so the chat's next history
            // fill asks the server what is there now, and its chat-list entry keeps the newest message still
            // stored, as after a deletion that lands once the top message is stored.
            let topMessages = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "chat list hole fill, top messages")
            let _ = transaction.addMessages(topMessages, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: additionalMessages, logTag: "State", logPrefix: "chat list hole fill, reply targets"), location: .Random)
```

### Production replacement 11 in `submodules/TelegramCore/Sources/State/Holes.swift`

Old:

```swift
                transaction.resetPeerGroupSummary(groupId: groupId, namespace: Namespaces.Message.Cloud, summary: summary)
            }
        })
        |> ignoreValues
    }
}
```

New:

```swift
                transaction.resetPeerGroupSummary(groupId: groupId, namespace: Namespaces.Message.Cloud, summary: summary)
            }
            return true
        })
        |> mapToSignal { written -> Signal<Never, NoError> in
            if written {
                return .complete()
            }
            return fetchChatListHole(postbox: postbox, network: network, accountPeerId: accountPeerId, groupId: groupId, hole: hole)
        }
    }
}
```


## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 465 tests and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+4 tests in `//submodules/TelegramCore:TelegramCoreTests`.

## Risks

- **A chat whose only stored message was the skipped top drops out of the list** until its next message (a group or
  channel stays, by its creation date). That is what a received deletion of that message does today; see Design for
  the rejected alternative.
- **The skip trusts the record.** A local-only deletion of a message the server still has would leave the chat
  without that top message until its next history fill; no such path exists today (A2, Risks).
- **Refetch under a long outage.** Each attempt that takes longer than the bound (270 s) fetches again. A healthy link
  ends the loop at the next attempt; an attempt can be redone once when its fetch alone was slow (the time is taken at
  the first request's send). The reset runs only in the app: the notification extension never resets (owner rule).
  Since the G-B fix round a stale attempt keeps its confirmation and the restarts back off (1 s doubling to 60 s), so
  an attempt slow because of its confirmation converges; one whose page alone stays slower than 270 s still repeats,
  at most once a minute after the first few, and never gives up. A stale attempt's refresh also stores the answer's
  peers (`updatePeers` in `applyStoredMessageConfirmation`), as any slow answer's would.
- **`FetchedAnswerAge.maximum` is shared** with the history fills; the age tests restore it in a teardown block.
- **The first type-check risk** (verification here was parse-only): the labeled tuple `(fetchedChats:, fetchStartedAt:)`
  through `deferred` and `map` in both functions. Should it not type-check, a small `private struct` with the two
  fields replaces the tuple; nothing else depends on its shape.
- Composition: the anchors are D4's text, which no other task changes; the names come from A2.
- Owner rules: TelegramCore only; no public API; no encoding change; no UIKit. Swift 6.4 shape: the `deferred`,
  `map` and `mapToSignal` closures are passed directly and capture no `var` and nothing weak; the restart is a call of
  the function itself.

## Commit message

```
TelegramCore: the account reset and the chat-list fill keep deleted top messages deleted

A dialog's top message deleted while messages.getDialogs or the ghost-tail
confirmation was in flight was stored again by the reset or the chat-list
hole fill and became the chat's preview. Both now skip every top message and
reply target on Postbox's record of recent deletions (D2): the chat keeps its
hole from that message up and takes its preview from the newest message
still stored. Answers older than the record keeps a deletion (the
confirmation retries until it succeeds) write nothing, and the reset or the
fill fetches again; neither gives up.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
