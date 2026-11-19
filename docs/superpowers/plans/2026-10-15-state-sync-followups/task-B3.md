# Task B3: confirmation deletions fire the received-deletion events (owner decision D1), the pipe after the commit

Area B (reset, chat list, deletion events). Machine-readable edits: `tasks-B.json`, id `B3`. Source item:
`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, "Deletion events". Owner decision D1
(2026-10-15): confirmation deletions (reset ghost tail, chat-list fill, history fills) fire the same app events as a
received deletion; the ids reach `messagesRemovedContext` / `deletedMessagesPipe` exactly as the replay's deletions
do.

Independent of B1 and B2 (all three apply in any order; checked). Revised by the controller rulings (2026-10-16):
the `deletedMessages` pipe fires only once the deleting transaction has committed. It edits:
- `AccountStateManager.swift`;
- `StoredMessageConfirmation.swift`: inside `applyStoredMessageConfirmation`, not at the end of the file, where area
  D appends its helper;
- `submodules/Postbox/Sources/Postbox.swift`: the new `Transaction.afterCommit(_:)` (three anchors untouched by A2
  and A4: `Transaction`'s init, `PostboxImpl.currentUpdatedState`, and the end of `internalTransaction`).

It adds:
- one production file, `StoredMessageConfirmationDeletionReporters.swift`;
- one TelegramCore test file and one Postbox test file (`TransactionAfterCommitTests.swift`).

It needs **no edit** in `fetchMessageHistoryHole` (area A's), `ResetState.swift`, `fetchChatListHole`,
`ManagedChatListHoles`, `ManagedMessageHistoryHoles` or `Account.swift`.

## Goal

Every message `applyStoredMessageConfirmation` deletes must reach the two places a received deletion reaches, under
the same names:
- `MessagesRemovedContext` (`synchronouslyIsMessageDeletedRemotely` and `…Interactively`, which
  `ChatHistoryListNode` uses to animate a removal);
- `AccountStateManager.deletedMessages` (the pipe `ChatListSearchListPaneNode` filters search results with).

Today only the storage changes.

## Today (HEAD 2ffe3d39aa)

- **What a received deletion fires.**
  - `StateReplay.swift:857-870` deletes and collects the ids: `.DeleteMessagesWithGlobalIds` (private chats and basic
    groups, whose ids are account-global) as `.global(id)`, and `.DeleteMessages` (channels) as `.messageId(id)`.
  - Every caller of `replayFinalState` (`AccountStateManager.swift:763-766, 937-940, 1100-1103, 1401-1404,
    1450-1453, 1553-1556`) then calls `messagesRemovedContext.addIsMessagesDeletedInteractively` and
    `addIsMessagesDeletedRemotely` with them, inside the replay's Postbox transaction.
  - The ids also travel in `AccountFinalStateEvents.deletedMessageIds`; the `processEvents` operation puts them on
    `deletedMessagesPipe` (`:1333-1335`) on the manager's queue.
- `MessagesRemovedContext` (`:64-125`) looks ids up with the same mapping (`:74-79`, `:94-99`). `DeletedMessageId`
  is `public enum { case global(Int32), messageId(MessageId) }` (`:59-62`).
- **Owners.**
  - The outer `AccountStateManager` owns `messagesRemovedContext` (`:2164`) and passes it to the Impl.
  - The Impl owns `deletedMessagesPipe` (`:337`, `private`), exposed as `deletedMessages` (`:338`; outer `:2076`).
  - The one other writer is `notifyDeletedMessages(messageIds:)` (Impl `:1920`, outer `:2274`), used by interactive
    deletion (`DeleteMessagesInteractively.swift:167`). It names every id `.messageId`, so it is not the replay's
    naming.
- **Consumers in the app.**
  - `ChatListSearchListPaneNode.swift:4825` (`stateManager.deletedMessages`).
  - `ChatHistoryListNode.swift:4238` (`engine.messages.synchronouslyIsMessageDeletedInteractively`, checked when a
    view update removes a message).
- **`applyStoredMessageConfirmation`** (`StoredMessageConfirmation.swift:306-352`) deletes in the caller's
  transaction and returns the ids. Its doc (`:298-300`) says the events are not emitted.
- **Callers.**
  - The reset (`ResetState.swift:112`, result unused).
  - The chat-list fill (`Holes.swift:1402`, logged only).
  - The history fill (`Holes.swift:1208`, inside `fetchMessageHistoryHole`, area A's body, result unused). The
    history fills are started from seven sites, none of which holds the state manager:
    - `ManagedMessageHistoryHoles.swift:204`;
    - `ChatHistoryPreloadManager.swift:115`;
    - `SparseMessageList.swift:363, 451`;
    - `ReplyThreadHistory.swift:314, 939`;
    - `ForumChannels.swift:638`.
- Every caller passes `mediaBox: postbox.mediaBox`. `Transaction` keeps its Postbox `private weak`, so the
  transaction cannot name the account.

## Design

- **A process-wide registry keyed by the account Postbox's media box**: the new file
  `StoredMessageConfirmationDeletionReporters.swift`, an internal class with `static let shared`, an `NSLock`, and
  entries holding a weak `MediaBox` plus a report closure.
  - `register(mediaBox:report:) -> Disposable` prunes dead entries, then adds one.
  - `report(_:mediaBox:)` calls every live entry for that media box. It copies them under the lock and calls them
    outside it, and does nothing for an empty list.
  - Precedent for the shape: `NetworkLivenessProbeLimiter.shared` (`NetworkLivenessFallback.swift:62-99`).
  - A Postbox has exactly one media box and an account one state manager. Each process has its own registry; the
    extensions' `standaloneStateManager` registers too, harmlessly.
  - A confirmation applied with no registered manager reports nothing: a fill a test drives without a manager, or the
    applier's direct tests in `StoredMessageConfirmationTests`.
- **Who registers.** `AccountStateManager.init` (outer class), at its end, after `self.impl` exists:
  `register(mediaBox: postbox.mediaBox, report: { [weak self] ids in self?.noteStoredMessageConfirmationDeletions(ids) })`.
  The disposable is held in `private var storedMessageConfirmationDeletionsRegistration: Disposable?` and disposed in
  a new outer `deinit`. Weak, so the registry never keeps a manager (or its Impl) alive; B2's teardown test relies on
  that.
- **Who reports.** `applyStoredMessageConfirmation`, right after `let deletedIds = regularIds + channelIds`:
  `StoredMessageConfirmationDeletionReporters.shared.report(deletedIds, mediaBox: mediaBox, transaction: transaction)`.
  The applier's signature is unchanged, so all three callers, area A's included, report without an edit. A report
  closure gets the ids and the deleting transaction: `([MessageId], Transaction) -> Void`.
- **Naming, exactly as the replay names its deletions.** `extension DeletedMessageId { init(receivedDeletionOf:) }`:
  CloudUser/CloudGroup → `.global(id.id)`, anything else → `.messageId(id)`. That is the replay's mapping and
  `MessagesRemovedContext`'s lookup mapping. The existing `notifyDeletedMessages(messageIds:)` is not reused, because
  it names every id `.messageId`, which `MessagesRemovedContext` would never match for a private chat.
- **`noteStoredMessageConfirmationDeletions(_:)`** (outer class, private) runs on the Postbox queue, inside the
  confirmation's transaction.
  - It adds the mapped ids to `messagesRemovedContext`, both Interactively and Remotely, as the replay does inside
    its transaction. A history view updated by that transaction then finds them and animates the removal like a
    received deletion.
  - It then defers `impl.with { $0.notifyConfirmedDeletions(mapped) }` with `transaction.afterCommit`; the new Impl
    method puts the already-named ids on `deletedMessagesPipe` when the list is non-empty.
- **The pipe fires once the deleting transaction has committed** (controller ruling, 2026-10-16), from the manager's
  queue, not at the end of a poll cycle.
  - Firing from inside the transaction (the first draft: `impl.with` straight from the report) let a receiver hear of
    a deletion that no read could see yet: the manager's queue runs while the Postbox queue is still inside the
    transaction. The replay's pipe, too, fires after its commit (through `processEvents`).
  - `Transaction.afterCommit(_:)` (Postbox, additive public API): the action is kept by `PostboxImpl`
    (`currentAfterCommitActions`) and run on the Postbox queue at the end of `internalTransaction`, after
    `valueBox.commit()` and before the transaction's result is delivered, in the order added. There is one place a
    `Transaction` is made (`internalTransaction`), so one place they run.
  - The rest stays as drafted: a fill is not part of any poll cycle, and `notifyDeletedMessages` (interactive
    deletions) fires from the manager's queue too. The reset could join its cycle's events, but only by threading the
    ids out of `_internal_resetAccountState` (`Signal<Never, NoError>`), and it would then need to tell the applier
    not to report: two paths for one event. The one consumer (the search pane) only filters, so the order against a
    cycle's other events does not matter.
  - `messagesRemovedContext` still gets the ids inside the transaction, as the replay's do: a history view updated by
    that transaction reads them when it animates the removal.
- **Rejected:**
  - A `deleted:` callback parameter threaded through `fetchMessageHistoryHole` and its seven callers. That edits area
    A's body and many unrelated files.
  - Keying by Postbox. The applier never gets the Postbox, and `Transaction.postbox` is private.
  - `ObjectIdentifier` keys. An identifier can be reused after a media box dies; weak references cannot be.
  - A Postbox-level deletion hook. Postbox cannot tell a confirmation deletion from any other. (`afterCommit` is a
    general hook, not a deletion hook.)
  - For "after the commit": `Queue.async` onto the Postbox queue (it runs inline when already on that queue, so before
    the commit); `Postbox.sharedQueue.justDispatch` (couples to every Postbox using the shared queue, which
    `PostboxFixture` does not); threading the deleted ids out of the three callers' transactions (edits in A's and
    D's code for one event).

## Edits

1. New production file `submodules/TelegramCore/Sources/State/StoredMessageConfirmationDeletionReporters.swift` (full
   code in `tasks-B.json`, `B3.newProdFiles[0]`). It holds the registry and `DeletedMessageId.init(receivedDeletionOf:)`.
   It imports Foundation, Postbox and SwiftSignalKit, and no UIKit.
2. `AccountStateManager.swift`, Impl: the anchor is Impl's `notifyDeletedMessages(messageIds:)` (HEAD `:1920-1922`,
   8-space indent). `func notifyConfirmedDeletions(_ ids: [DeletedMessageId])` is appended after it.
3. `AccountStateManager.swift`, outer class: the anchor is `    let messagesRemovedContext = MessagesRemovedContext()\n`
   (HEAD `:2164`, the only `= MessagesRemovedContext()` in the file). After it,
   `private var storedMessageConfirmationDeletionsRegistration: Disposable?` is inserted, with a doc line.
4. `AccountStateManager.swift`, outer `init`: the anchor is the `isPremiumUpdatedImpl = { [weak self] in … }`
   assignment and the init's closing brace (HEAD `:2215-2218`). The registration is appended before the brace, and a
   new `deinit { self.storedMessageConfirmationDeletionsRegistration?.dispose() }` after it.
5. `AccountStateManager.swift`, outer class: the anchor is the outer `notifyDeletedMessages(messageIds:)` (HEAD
   `:2274-2278`, 4-space indent). The documented `private func noteStoredMessageConfirmationDeletions(_ ids:
   [MessageId])` is appended after it.
6. `StoredMessageConfirmation.swift`, doc of `applyStoredMessageConfirmation`: the anchor is HEAD `:298-300`. "Only
   the storage is the same: … are not emitted here; the caller gets the ids." becomes the D1 statement (same events,
   through the manager registered for `mediaBox`; only storage when none is).
7. `StoredMessageConfirmation.swift`, `applyStoredMessageConfirmation`: the anchor is
   `    let deletedIds = regularIds + channelIds\n` (HEAD `:347`). After it, a two-line comment and the `report` call
   (with the transaction) are inserted. The log line and the return are unchanged.
8. New test file `submodules/TelegramCore/Tests/StateSync/ConfirmationDeletionEventTests.swift` (full code in
   `tasks-B.json`, `B3.newTestFiles[0]`).
9. `Postbox.swift`, `Transaction`: after its `fileprivate init(queue:postbox:)`, the documented
   `public func afterCommit(_ f: @escaping () -> Void)` (asserts the transaction is open; hands `f` to the Postbox).
10. `Postbox.swift`, `PostboxImpl`: after `private var currentUpdatedState: PostboxCoding?`, the
    `currentAfterCommitActions` list and `fileprivate func addAfterCommitAction(_:)`.
11. `Postbox.swift`, `internalTransaction`: after `self.currentUpdatedState = nil` (after the commit), the actions are
    taken from the list and run.
12. New Postbox test file `submodules/Postbox/Tests/TransactionAfterCommitTests.swift`.

## Tests

`ConfirmationDeletionEventTests` (new file, `StateSyncTestCase`). It uses only existing API: `stateManager.deletedMessages`,
`synchronouslyIsMessageDeletedRemotely/Interactively`, `DeletedMessageId`. Helpers:
- `observeDeletedMessages()`: `fixture.observe(stateManager.deletedMessages)`, then a manager-queue round trip, so the
  subscription is in place (it lands through `runOn(queue)`).
- `deliveries(_:)`: waits up to 5 s for the first delivery, then makes one more round trip so that a duplicate would
  land, and returns every delivery.

The fill tests make the manager (`makeStateManager()`) but never `reset()` it: the registration happens in `init`,
and no poll runs.

| Test | Scenario | After the fix |
|---|---|---|
| `testResetGhostTailDeletionFiresTheReceivedDeletionEventsOnce` | Private chat 200, stored 10 and 11. The reset's page has top 10; `messages.getMessages` answers `[]`. Inline reset sequence, so the observer subscribes between `makeStateManager()` and `resetStateManager()`. | deliveries `[[.global(11)]]`; Remotely and Interactively of `[11, 10]` both `[11]` |
| `testChatListFillDeletionFiresTheReceivedDeletionEventsOnce` | Channel 300, stored 20 and 21. A root `fetchChatListHole` page with top 20; `channels.getMessages` answers `[]`. | deliveries `[[.messageId(300:21)]]`; both lookups of `[21, 20]` return `[21]` |
| `testHistoryFillDeletionFiresTheReceivedDeletionEventsOnce` | Private chat 500, stored 10-13 under a hole. `getHistory` answers [12, 10]; `messages.getMessages` answers 11 (edited). Uses the `HistoryFillReconciliationTests` helpers `storeHistoryFillMessages`, `addHistoryFillHole`, `runHistoryFill` and `downwardFillDirection`. | deliveries `[[.global(13)]]` (the refreshed 11 is not reported); both lookups of `[13, 11]` return `[13]` |
| `testConfirmationDeletionIsDeliveredOnlyOnceItsTransactionHasCommitted` | Private chat 200, stored 11. `applyStoredMessageConfirmation` (11 missing) runs inside a test transaction that then waits 0.5 s for the observer, still open. | 0 deliveries while the transaction is open; then `[[.global(11)]]`, and 11 is gone and known to `MessagesRemovedContext` |

`TransactionAfterCommitTests` (Postbox, new file, `PostboxFixture`): two actions added in one transaction run after
its body, with the transaction closed (`disposed`), in order, before `fixture.transaction` returns its result, and the
next transaction runs none of them again. That is the discriminating pin for "after the commit": the TelegramCore
test above shows the receiver's side (no delivery while the transaction is open), which a read at delivery time could
not show, because any read waits behind the transaction on the Postbox queue.

Each test first checks its precondition: the message is deleted from storage, as today.

**Expected RED** (tests applied, B3 production not).
- **PostboxTests: compile-RED**: `value of type 'Transaction' has no member 'afterCommit'`
  (TransactionAfterCommitTests.swift).
- **TelegramCoreTests: assert-RED** (the file uses no new symbol, so the target compiles). Each RED test takes about
  5 s, the `deliveries` wait. Each of the four fails with:
- `failed - condition not met; recorded 0 values` (from `SignalRecorder.wait`);
- `XCTAssertEqual failed: ("[]") is not equal to ("[[TelegramCore.DeletedMessageId.global(11)]]")`. The value differs
  per test: `.global(11)`, `.messageId(…21)` or `.global(13)`;
- `XCTAssertEqual failed: ("[]") is not equal to ("[…]")`, twice: the Remotely and Interactively lookups (once in
  the fourth test).

The storage preconditions pass, and so does the fourth test's "0 while open" (nothing is delivered at all). Against
the first draft (the pipe fired from inside the transaction) the fourth test fails there instead:
`XCTAssertEqual failed: ("Optional(1)") is not equal to ("Optional(0)") - the deletion event was delivered before its
transaction committed`. After the production edits all four TelegramCore tests and the Postbox test pass.

## Full code (added by the cross-area check)

Generated verbatim from `tasks-B.json`, entry `B3`; `apply_task.py` applies exactly this. Each replacement swaps its `old` text (which occurs exactly once in the file) for its `new` text.

### New test file `submodules/TelegramCore/Tests/StateSync/ConfirmationDeletionEventTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Owner decision D1 (2026-10-15): a message that a stored-message confirmation deletes (the account reset's
/// ghost tail, a chat-list hole fill's, a history fill's) fires the same app events as a received deletion. Its
/// id reaches `MessagesRemovedContext` (`synchronouslyIsMessageDeletedRemotely` and `…Interactively`) and
/// `AccountStateManager.deletedMessages` once, named as the replay names it: a private-chat or basic-group
/// message by its account-global id (`.global`), a channel message by its full id (`.messageId`); the pipe only
/// once the deleting transaction has committed. Until the fix only the storage changed. The fills are driven directly, with a state manager made for the account but not
/// started: it hears about the deletions without running a poll.
final class ConfirmationDeletionEventTests: StateSyncTestCase {
    /// The root list's first hole, at a `Namespaces.Peer.Empty` index, as the seed configuration and the reset add it.
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    /// Records `deletedMessages` of the manager `makeStateManager` made, subscribed before anything is deleted:
    /// the subscription lands on the manager's queue (`runOn`), and the round trip waits for it.
    private func observeDeletedMessages() -> SignalRecorder<[DeletedMessageId]> {
        let deleted = self.fixture.observe(self.stateManager.deletedMessages)
        self.managerQueueRoundTrip()
        return deleted
    }

    /// Every delivery so far, read once the first has arrived and the manager's queue has run whatever was queued
    /// behind it, so a duplicate would be counted too.
    private func deliveries(_ deleted: SignalRecorder<[DeletedMessageId]>, file: StaticString = #filePath, line: UInt = #line) -> [[DeletedMessageId]] {
        deleted.wait(timeout: 5.0, file: file, line: line, until: { !$0.isEmpty })
        self.managerQueueRoundTrip(file: file, line: line)
        return deleted.values
    }

    /// The account reset deletes the stored private message above the dialog's top that messages.getMessages no
    /// longer returns (11). Its deletion is delivered once as `.global(11)` and is known to `MessagesRemovedContext`
    /// both ways, as the replay's deletions are; the kept top message (10) is not.
    func testResetGhostTailDeletionFiresTheReceivedDeletionEventsOnce() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "deleted during the gap")
        self.fixture.seedAccount(state: self.state(pts: 100))
        // `startAccountReset` makes the manager and starts it in one step; the observer must subscribe in between.
        self.makeStateManager()
        let deleted = self.observeDeletedMessages()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate + 10, text: "top")],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let deletedId = self.messageId(user, 11)
        let keptId = self.messageId(user, 10)
        XCTAssertNil(self.fixture.message(deletedId), "precondition: the reset deleted 11")
        XCTAssertEqual(self.deliveries(deleted), [[.global(11)]])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedRemotely(ids: [deletedId, keptId]), [deletedId])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedInteractively(ids: [deletedId, keptId]), [deletedId])
    }

    /// A chat-list hole fill deletes the stored channel post above the dialog's top that channels.getMessages no
    /// longer returns (21). Its deletion is delivered once as `.messageId`, the way the replay names a channel
    /// deletion.
    func testChatListFillDeletionFiresTheReceivedDeletionEventsOnce() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(300, pts: 60, storedMessageId: 20)
        self.fixture.storeMessage(peerId: channel, id: 21, timestamp: self.baseDate + 1, authorId: nil, text: "deleted")
        self.makeStateManager()
        let deleted = self.observeDeletedMessages()
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(300), topMessage: 20, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 20, channelId: 300, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 300, title: "C300")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [])))

        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished), true, "the fill did not complete")

        let deletedId = self.messageId(channel, 21)
        let keptId = self.messageId(channel, 20)
        XCTAssertNil(self.fixture.message(deletedId), "precondition: the fill deleted 21")
        XCTAssertEqual(self.deliveries(deleted), [[.messageId(deletedId)]])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedRemotely(ids: [deletedId, keptId]), [deletedId])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedInteractively(ids: [deletedId, keptId]), [deletedId])
    }

    /// A history fill confirms the two stored messages its answer left out: 13 is gone and deleted, 11 is still
    /// there and refreshed. Only 13 is delivered, once, as `.global(13)`.
    func testHistoryFillDeletionFiresTheReceivedDeletionEventsOnce() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11, 12, 13], text: "old")
        self.addHistoryFillHole(peerId)
        self.makeStateManager()
        let deleted = self.observeDeletedMessages()
        self.server.on("messages.getHistory", .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12, text: "new"),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "new")
        ])))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 11, peerUserId: 500, fromUserId: 500, date: self.baseDate + 11, text: "edited")
        ])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        let deletedId = self.messageId(peerId, 13)
        let refreshedId = self.messageId(peerId, 11)
        XCTAssertNil(self.fixture.message(deletedId), "precondition: the fill deleted 13")
        XCTAssertEqual(self.fixture.message(refreshedId)?.text, "edited", "precondition: the fill refreshed 11")
        XCTAssertEqual(self.deliveries(deleted), [[.global(13)]], "only the deleted message, not the refreshed one")
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedRemotely(ids: [deletedId, refreshedId]), [deletedId])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedInteractively(ids: [deletedId, refreshedId]), [deletedId])
    }

    /// `deletedMessages` hears of a confirmation deletion only once the deleting transaction has committed, so no
    /// receiver is told of a deletion it cannot read yet. The confirmation is applied here inside a transaction the
    /// test keeps open for 0.5 s: nothing is delivered while it is open, and the deletion exactly once after it
    /// committed. A report that hopped to the manager's queue straight from inside the transaction (this task's
    /// first draft) was delivered while the transaction was still open.
    func testConfirmationDeletionIsDeliveredOnlyOnceItsTransactionHasCommitted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "deleted")
        self.makeStateManager()
        let deleted = self.observeDeletedMessages()
        let deletedId = self.messageId(user, 11)
        let versions = self.fixture.transaction { transaction -> [MessageId: UInt32] in
            var result: [MessageId: UInt32] = [:]
            if let message = transaction.getMessage(deletedId) {
                result[deletedId] = message.stableVersion
            }
            return result
        } ?? [:]
        let mediaBox = self.fixture.postbox.mediaBox
        let confirmation = StoredMessageConfirmation(existing: [], peers: AccumulatedPeers(), missing: Set([deletedId]))

        let deliveredWhileOpen = self.fixture.transaction { transaction -> Int in
            let _ = applyStoredMessageConfirmation(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, mediaBox: mediaBox, confirmation: confirmation, versions: versions)
            // Still inside the deleting transaction: an event sent now has the time to reach the observer.
            let deadline = Date().addingTimeInterval(0.5)
            while deleted.values.isEmpty && Date() < deadline {
                usleep(10_000)
            }
            return deleted.values.count
        }

        XCTAssertEqual(deliveredWhileOpen, 0, "the deletion event was delivered before its transaction committed")
        XCTAssertNil(self.fixture.message(deletedId), "precondition: the confirmation deleted 11")
        XCTAssertEqual(self.deliveries(deleted), [[.global(11)]])
        XCTAssertEqual(self.stateManager.synchronouslyIsMessageDeletedRemotely(ids: [deletedId]), [deletedId])
    }
}
```

### New test file `submodules/Postbox/Tests/TransactionAfterCommitTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// `Transaction.afterCommit`: an action runs once its transaction has committed, after the transaction's body
/// and before its result is delivered, on the Postbox queue, in the order the actions were added. TelegramCore
/// fires a stored-message confirmation's deletion events from one, so that no receiver hears of a deletion it
/// cannot read yet (owner decision D1).
final class TransactionAfterCommitTests: XCTestCase {
    /// What happened, in order, from any queue.
    private final class EventLog {
        private let lock = NSLock()
        private var events: [String] = []

        func append(_ event: String) {
            self.lock.lock()
            self.events.append(event)
            self.lock.unlock()
        }

        var all: [String] {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.events
        }
    }

    private var fixture: PostboxFixture?

    override func tearDown() {
        self.fixture?.close()
        self.fixture = nil
        super.tearDown()
    }

    /// The actions run after the body, with the transaction closed (`disposed` is set right before the commit),
    /// in the order they were added, before the transaction's result reaches its subscriber; the next
    /// transaction runs none of them again.
    func testActionsRunAfterTheCommitInOrderAndBeforeTheResult() {
        let fixture = PostboxFixture(name: "TransactionAfterCommitTests")
        self.fixture = fixture
        let log = EventLog()

        fixture.transaction { transaction -> Void in
            transaction.afterCommit {
                log.append(transaction.disposed ? "first action, transaction closed" : "first action, transaction open")
            }
            transaction.afterCommit {
                log.append("second action")
            }
            log.append("body")
        }
        log.append("result")
        fixture.transaction { _ -> Void in
            log.append("next transaction")
        }

        XCTAssertEqual(log.all, ["body", "first action, transaction closed", "second action", "result", "next transaction"])
    }
}
```

### New production file `submodules/TelegramCore/Sources/State/StoredMessageConfirmationDeletionReporters.swift`

```swift
import Foundation
import Postbox
import SwiftSignalKit

/// Where `applyStoredMessageConfirmation` reports the messages it deleted, so that they fire the events a received
/// deletion fires (owner decision D1, 2026-10-15): `MessagesRemovedContext` and `AccountStateManager.deletedMessages`.
/// A confirmation deletion is a deletion the server made while the account was not listening.
///
/// The confirmation is applied inside the account reset, the chat-list hole fill and every history fill, and the
/// history fills are started from call sites that hold no state manager (ManagedMessageHistoryHoles,
/// ChatHistoryPreloadManager, SparseMessageList, ReplyThreadHistory, ForumChannels). What every application does
/// pass is the account Postbox's media box (`postbox.mediaBox`), so each `AccountStateManager` registers here under
/// its Postbox's media box, and no fill had to change. A Postbox has one media box, and an account one state
/// manager. A confirmation applied with a media box that no manager is registered for (a fill a test drives without
/// one) reports nothing; its storage change is the same.
final class StoredMessageConfirmationDeletionReporters {
    private final class Entry {
        weak var mediaBox: MediaBox?
        let report: ([MessageId], Transaction) -> Void

        init(mediaBox: MediaBox, report: @escaping ([MessageId], Transaction) -> Void) {
            self.mediaBox = mediaBox
            self.report = report
        }
    }

    static let shared = StoredMessageConfirmationDeletionReporters()

    private let lock = NSLock()
    private var entries: [Entry] = []

    /// Calls `report` with the ids that each confirmation applied with `mediaBox` deletes, and the transaction that
    /// deletes them, until the returned disposable is disposed. `report` runs inside that transaction, on the
    /// Postbox queue, so it must not wait for that Postbox; what must not be seen before the deletion is committed
    /// it defers with `transaction.afterCommit`.
    func register(mediaBox: MediaBox, report: @escaping ([MessageId], Transaction) -> Void) -> Disposable {
        let entry = Entry(mediaBox: mediaBox, report: report)
        self.lock.lock()
        // An entry whose media box is gone is never reported to again.
        self.entries.removeAll(where: { $0.mediaBox == nil })
        self.entries.append(entry)
        self.lock.unlock()
        return ActionDisposable { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.lock.lock()
            strongSelf.entries.removeAll(where: { $0 === entry })
            strongSelf.lock.unlock()
        }
    }

    /// Hands `ids`, which a confirmation applied with `mediaBox` deleted in `transaction`, to every registration
    /// for `mediaBox`. Does nothing for an empty `ids`.
    func report(_ ids: [MessageId], mediaBox: MediaBox, transaction: Transaction) {
        if ids.isEmpty {
            return
        }
        self.lock.lock()
        let reports = self.entries.filter({ $0.mediaBox === mediaBox }).map({ $0.report })
        self.lock.unlock()
        for report in reports {
            report(ids, transaction)
        }
    }
}

extension DeletedMessageId {
    /// `id` named as a received deletion names it: a private-chat or basic-group message by its account-global id
    /// (`.DeleteMessagesWithGlobalIds` in StateReplay.swift), any other by its full id (`.DeleteMessages`, channel
    /// messages). `MessagesRemovedContext` looks ids up the same way.
    init(receivedDeletionOf id: MessageId) {
        if id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
            self = .global(id.id)
        } else {
            self = .messageId(id)
        }
    }
}
```

### Production replacement 1 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
        func notifyDeletedMessages(messageIds: [MessageId]) {
            self.deletedMessagesPipe.putNext(messageIds.map { .messageId($0) })
        }
```

New:

```swift
        func notifyDeletedMessages(messageIds: [MessageId]) {
            self.deletedMessagesPipe.putNext(messageIds.map { .messageId($0) })
        }

        /// Messages a stored-message confirmation deleted (`AccountStateManager.noteStoredMessageConfirmationDeletions`),
        /// already named as the replay names its deletions.
        func notifyConfirmedDeletions(_ ids: [DeletedMessageId]) {
            if !ids.isEmpty {
                self.deletedMessagesPipe.putNext(ids)
            }
        }
```

### Production replacement 2 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
    let messagesRemovedContext = MessagesRemovedContext()
```

New:

```swift
    let messagesRemovedContext = MessagesRemovedContext()

    /// This manager's registration with `StoredMessageConfirmationDeletionReporters` (owner decision D1),
    /// disposed in `deinit`.
    private var storedMessageConfirmationDeletionsRegistration: Disposable?
```

### Production replacement 3 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
        isPremiumUpdatedImpl = { [weak self] in
            self?.isPremiumUpdated?()
        }
    }
```

New:

```swift
        isPremiumUpdatedImpl = { [weak self] in
            self?.isPremiumUpdated?()
        }

        // Owner decision D1: the messages a stored-message confirmation of this account deletes fire this manager's
        // deletion events. Every confirmation is applied with the account Postbox's media box.
        self.storedMessageConfirmationDeletionsRegistration = StoredMessageConfirmationDeletionReporters.shared.register(mediaBox: postbox.mediaBox, report: { [weak self] ids, transaction in
            self?.noteStoredMessageConfirmationDeletions(ids, transaction: transaction)
        })
    }

    deinit {
        self.storedMessageConfirmationDeletionsRegistration?.dispose()
    }
```

### Production replacement 4 in `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Old:

```swift
    func notifyDeletedMessages(messageIds: [MessageId]) {
        self.impl.with { impl in
            impl.notifyDeletedMessages(messageIds: messageIds)
        }
    }
```

New:

```swift
    func notifyDeletedMessages(messageIds: [MessageId]) {
        self.impl.with { impl in
            impl.notifyDeletedMessages(messageIds: messageIds)
        }
    }

    /// Owner decision D1: messages a stored-message confirmation deleted (`applyStoredMessageConfirmation`: the
    /// account reset's ghost tail, a chat-list hole fill's, a history fill's) fire the events a received deletion
    /// fires, under the names the replay gives its deletions (`DeletedMessageId(receivedDeletionOf:)`).
    /// `messagesRemovedContext` gets them at once, inside the confirmation's `transaction`, as the replay adds its
    /// deletions inside its own, so a history view updated by that transaction already finds them there.
    /// `deletedMessages` gets them once that transaction has committed (`afterCommit`), from this manager's queue,
    /// so no receiver hears of a deletion it cannot read yet; a fill is not part of a poll cycle whose events they
    /// could join. Called on the Postbox queue.
    private func noteStoredMessageConfirmationDeletions(_ ids: [MessageId], transaction: Transaction) {
        let deletedIds = ids.map(DeletedMessageId.init(receivedDeletionOf:))
        self.messagesRemovedContext.addIsMessagesDeletedInteractively(ids: deletedIds)
        self.messagesRemovedContext.addIsMessagesDeletedRemotely(ids: deletedIds)
        let impl = self.impl
        transaction.afterCommit {
            impl.with { impl in
                impl.notifyConfirmedDeletions(deletedIds)
            }
        }
    }
```

### Production replacement 5 in `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift`

Old:

```swift
///   `_internal_deleteMessages`). Only the storage is the same: the replay's deletion events
///   (`deletedMessageIds`, which feed `messagesRemovedContext` and `deletedMessagesPipe`) are not emitted
///   here; the caller gets the ids.
```

New:

```swift
///   `_internal_deleteMessages`). It fires the replay's deletion events too (owner decision D1): the ids reach
///   `messagesRemovedContext` (inside this transaction) and `deletedMessages` (once it has committed) of the
///   account's state manager, found by `mediaBox` (`StoredMessageConfirmationDeletionReporters`). With no manager
///   registered for `mediaBox`, only the storage changes.
```

### Production replacement 6 in `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift`

Old:

```swift
    let deletedIds = regularIds + channelIds
```

New:

```swift
    let deletedIds = regularIds + channelIds
    // The received-deletion events (owner decision D1): reported inside this transaction, as the replay reports
    // its deletions inside its own; the deletedMessages pipe fires once it has committed.
    StoredMessageConfirmationDeletionReporters.shared.report(deletedIds, mediaBox: mediaBox, transaction: transaction)
```

### Production replacement 7 in `submodules/Postbox/Sources/Postbox.swift`

Old:

```swift
    fileprivate init(queue: Queue, postbox: PostboxImpl) {
        assert(queue.isCurrent())

        self.queue = queue
        self.postbox = postbox
    }
```

New:

```swift
    fileprivate init(queue: Queue, postbox: PostboxImpl) {
        assert(queue.isCurrent())

        self.queue = queue
        self.postbox = postbox
    }

    /// Runs `f` on the Postbox queue once this transaction has committed, after everything it wrote can be read
    /// by the next transaction and before its own result is delivered. For work that must not be seen before the
    /// writes it reports (TelegramCore: the deletion events of a stored-message confirmation). Actions run in the
    /// order they were added. `f` must stay short: it must not wait for this Postbox, nor start a transaction of it
    /// synchronously (hand such work to another queue, as a dispatch does).
    public func afterCommit(_ f: @escaping () -> Void) {
        assert(!self.disposed)
        self.postbox?.addAfterCommitAction(f)
    }
```

### Production replacement 8 in `submodules/Postbox/Sources/Postbox.swift`

Old:

```swift
    private var currentUpdatedState: PostboxCoding?
```

New:

```swift
    private var currentUpdatedState: PostboxCoding?
    /// What `Transaction.afterCommit` asked to run once the current transaction has committed.
    private var currentAfterCommitActions: [() -> Void] = []

    fileprivate func addAfterCommitAction(_ f: @escaping () -> Void) {
        self.currentAfterCommitActions.append(f)
    }
```

### Production replacement 9 in `submodules/Postbox/Sources/Postbox.swift`

Old:

```swift
        if let currentUpdatedState = self.currentUpdatedState {
            self.statePipe.putNext(currentUpdatedState)
        }
        self.currentUpdatedState = nil
```

New:

```swift
        if let currentUpdatedState = self.currentUpdatedState {
            self.statePipe.putNext(currentUpdatedState)
        }
        self.currentUpdatedState = nil

        // Transaction.afterCommit: the transaction has committed.
        if !self.currentAfterCommitActions.isEmpty {
            let actions = self.currentAfterCommitActions
            self.currentAfterCommitActions = []
            for action in actions {
                action()
            }
        }
```

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 461 tests and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+4 TelegramCore tests and +1 Postbox test, all RED before the fix. In plan order, add 4 and 1 to the counts after
B2. PostboxTests are not in the default suite: run `--target //submodules/Postbox:PostboxTests` too.

## Risks

- **A process-global registry.** It is small and lock-guarded, and holds no strong reference to a manager or a media
  box. Two managers on one Postbox would both report. That does not happen today: one manager per account, and the
  extensions open their own Postbox in their own process. Note it if a second manager per Postbox is ever added.
- **`report` runs inside the confirmation's transaction.** `noteStoredMessageConfirmationDeletions` takes only the
  context's lock and dispatches to the manager's queue, and it never waits for the Postbox. Keep it that way: a
  report that waited for the Postbox would deadlock the transaction.
- **The pipe fires after the commit**, from an `afterCommit` action that hops to the manager's queue. Actions run on
  the Postbox queue before the transaction's result is delivered: an action must stay short, must never wait for
  the Postbox and must not start one of its transactions synchronously (this one only dispatches; on the path where
  the Postbox queue is the main queue, `PostboxImpl.transaction` runs a new transaction inline). `messagesRemovedContext` still changes inside the transaction, as the
  replay's does.
- **`Transaction.afterCommit` is new public Postbox API** (additive; Telegram-Mac shares Postbox and gains it unused).
  An action added after the transaction ended asserts (`disposed`); in release it is kept and runs after the next
  transaction of that Postbox.
- **A confirmation deletion now animates as a removal in an open chat**, through `MessagesRemovedContext`'s
  Interactively set, exactly as a received deletion does. That is the point of D1, but it is a visible change for
  fills.
- **Area A** owns `fetchMessageHistoryHole`. The history-fill test needs its call to keep passing
  `mediaBox: postbox.mediaBox`, the only shape today, and the `HistoryFillReconciliationTests` helpers to keep their
  names. If area A renames them, re-point the third test.
- **Area D** appends a helper at the end of `StoredMessageConfirmation.swift`. Edits 6 and 7 anchor inside
  `applyStoredMessageConfirmation`, at its doc and at `let deletedIds = …`. If area D reshapes the log block after
  `let deletedIds`, edit 7 still applies, since it anchors on that one line.
- Owner rules:
  - TelegramCore and Postbox only: no UIKit or availability; one public API addition, `Transaction.afterCommit`
    (registry, init, methods all internal); no encoding change. Rule 12: no `.postbox` or Postbox import outside
    TelegramCore and Postbox (both exempt).
  - `Queue.async`: `impl.with` is a real hop from the Postbox queue to the manager's queue, which is intended; the
    after-commit timing comes from `afterCommit`, not from a hop.
  - Swift 6.4 shape: the new closures (the registration's `[weak self]` report, the registry's `[weak self]`
    `ActionDisposable`, the `afterCommit` action, the `impl.with` block) all escape and are passed directly, and none
    captures a mutable local. The tests' `EventLog` is a class, so no closure captures a `var`.

## Commit message

```
Postbox, TelegramCore: confirmation deletions fire the received-deletion events

Messages that a stored-message confirmation deletes (the account reset's
ghost tail, a chat-list hole fill's, a history fill's) changed storage like a
received deletion but fired none of its events. Each AccountStateManager now
registers under its Postbox's media box with StoredMessageConfirmationDeletion-
Reporters, and applyStoredMessageConfirmation reports what it deleted there:
the ids reach messagesRemovedContext inside the transaction and the
deletedMessages pipe from the manager's queue once the transaction has
committed (the new Transaction.afterCommit), named as the replay names them
(.global for private chats and basic groups, .messageId for channels). No fill
or its callers changed.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
