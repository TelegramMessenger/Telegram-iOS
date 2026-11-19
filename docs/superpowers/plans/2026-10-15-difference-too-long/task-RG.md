# Task RG: the reset confirms stored messages above the fetched top messages (ghost tail)

## Goal

Before the reset's transaction, for every chat the reset's chat-list page carries, the stored Cloud messages above
the chat's top message are confirmed with the server (`confirmStoredMessages`, task CONF). In the reset's one
transaction, a candidate the server no longer has is deleted as a received deletion deletes it, and one it still
has is stored fresh (`applyStoredMessageConfirmation`, CONF). With no candidates, the normal case, no request is
sent (spec section 3 point 3 as amended 2026-10-15).

RG also adds the one ghost-tail rule the reset and the chat-list hole fill (LF) share,
`storedCloudMessagesAboveTopMessages`, appended to CONF's `StoredMessageConfirmation.swift`. It lives here, not in
CONF, because it reads with `Transaction.messageIdsInRange`, the Postbox API this task adds after CONF in plan
order. LF calls it and no longer defines it.

## Today (HEAD 9f61e6ca9c)

- `ResetState.swift:59` stores the dialogs' top messages with `.UpperHistoryBlock`, which removes the hole from the
  earliest stored id of each peer upward (`Postbox.swift:2204-2219`). A message deleted during the gap whose id is
  above the new top stays outside every hole: shown at once, and the chat-list preview.
- No `Transaction` API lists stored ids of a chat by id range:
  - `getMessages(peerId:namespace:from:includeFrom:to:limit:)` (`Postbox.swift:1080`) and `scanTopMessages`
    (`:1114`, implementation `:4446-4464`) walk the history in index (timestamp) order, so an imported message (new
    id, old date) above the top would be missed. Also, `scanTopMessages`' `return false` only leaves the inner
    `for`; the outer loop keeps reading until `limit`.
  - `getTopPeerMessageId(peerId:namespace:)` (`:372`) gives the highest stored id only.
  - `MessageHistoryIndexTable` is keyed by (peerId, namespace, id) (`MessageHistoryIndexTable.swift:59-64`), and
    `incomingMessageCountInRange` (`:224-243`) already range-scans it by id with exclusive `predecessor`/`successor`
    bounds.
- `FetchedChatList.topMessageIds` omits the folder (archive) dialogs: `FetchChatList.swift:374-388` appends their
  `storeMessages` but does not merge their `topMessageIds`. It has an entry only for a dialog with
  `top_message != 0` (`:142-146`).
- `fetchChatList` stores nothing: the page's peers (and so a channel's current access hash) reach Postbox only in
  the reset's transaction (`updatePeers(…fetchedChats.peers…)`).

## Design

- **Postbox addition** (named as the plan asks, with one defaulted parameter):
  `Transaction.messageIdsInRange(peerId:namespace:range:limit:fromUpperBound: Bool = false) -> [MessageId]`, read
  from the id index: lowest first, highest first with `fromUpperBound`; at most `limit` ids, `limit <= 0` returns
  all (the `ValueBox.range` convention). Area C uses it for a fill's `filledRange` (the direction serves
  "nearest the edge the fill started from").
- **One ghost-tail rule, shared with LF** (controller ruling 2): `storedCloudMessagesAboveTopMessages(transaction:
  fetchedChats:) -> (ids: [MessageId], versions: [MessageId: UInt32])`, appended to `StoredMessageConfirmation.swift`.
  - A chat's top is the higher of `fetchedChats.topMessageIds[peer]` and the highest Cloud id among
    `fetchedChats.storeMessages` for that peer. The second covers the archived dialogs, whose `topMessageIds`
    `fetchChatList` does not merge; the first covers a dialog whose top message the answer left out.
  - A dialog with top 0 has neither, so no candidates: it stores nothing, keeps its whole hole, and a later fill
    reconciles it (area C).
  - Candidates are the stored Cloud ids above the top, private chats, basic groups and channels only, read by id
    with `messageIdsInRange` in pages of 1000 (lowest first, continuing from the last id of a full page; the page
    size is an explicit Int32-sized value because `SqliteValueBox` binds the limit as `Int32(limit)`), with each
    candidate's `stableVersion` (`getMessage`).
  - This replaces the draft's reset-only `resetGhostTailCandidates` (top from `storeMessages` only, one
    `getTopPeerMessageId` per peer, then `limit: 0`). The two differed only for a dialog whose top message is
    missing from `storeMessages`.
- **Confirmation**: one read transaction after the chat list arrives runs the shared rule; with candidates,
  `confirmStoredMessages(…, source: .network(network), ids:, knownPeers: fetchedChats.peers)`. `knownPeers` makes
  a channel's request carry the page's fresh access hash, which the reset's transaction stores only later; the
  stored peer is the fallback (controller ruling 1). `CHANNEL_PRIVATE`/`CHANNEL_INVALID` leave that channel's
  candidates untouched; every other error is retried until it succeeds.
- **No candidates** returns nil and sends nothing.
- **Apply point: after both `addMessages` calls, before `resetIncomingReadStates`**, the same point as LF
  (controller ruling 2: one point for both). The draft applied before `addMessages(.UpperHistoryBlock)`; it moved.
  - The versions were read before either store, so a candidate that a store in this transaction writes again (the
    resolved reply targets, fetched after the confirmation, can carry any id) has a new version and is left alone:
    the newer write wins through the version check, instead of being deleted and re-added, which would also have
    removed its cached media.
  - The page's own top messages are never candidates (a candidate is above its chat's top), so `.UpperHistoryBlock`
    does not interact with the apply, and the holes end up the same at either point (`.Random` re-stores and
    deletions do not touch holes).
  - Before `resetIncomingReadStates`, so the server's read counts win over what the deletions adjust.
- The chain becomes flat: step 1 `fetchChatList -> FetchedAccountReset`, step 2 the write. `dialogsNotModified`
  completes step 1 with no value, so step 2 never runs. The body keeps its indentation.
- **No cap** on candidates: every one is visible at once, so each must be confirmed (`confirmStoredMessages` sends
  200 ids per request, sequentially). The usual count is 0.
- Rejected: `deleteMessagesInRange(top+1...)` without asking (the exploration's suggestion). It would delete a
  message sent or received while the dialogs request was in flight. Rejected: a per-chat watermark (owner
  amendment, spec section 3 point 3). Rejected: `scanTopMessages` (timestamp order, see Today). Rejected: putting
  the shared rule in CONF (it needs `messageIdsInRange`, which does not exist yet at CONF).

## Edits

1. `submodules/Postbox/Sources/MessageHistoryIndexTable.swift`, after `func exists(_ id: MessageId) -> Bool`:
```swift
    func exists(_ id: MessageId) -> Bool {
        return self.valueBox.exists(self.table, key: self.key(id))
    }

    func messageIdsInRange(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool) -> [MessageId] {
        var result: [MessageId] = []
        // The range bounds of `ValueBox.range` are exclusive.
        let lowerKey = self.key(MessageId(peerId: peerId, namespace: namespace, id: range.lowerBound)).predecessor
        let upperKey = self.key(MessageId(peerId: peerId, namespace: namespace, id: range.upperBound)).successor
        self.valueBox.range(self.table, start: fromUpperBound ? upperKey : lowerKey, end: fromUpperBound ? lowerKey : upperKey, keys: { key in
            result.append(MessageId(peerId: peerId, namespace: namespace, id: key.getInt32(8 + 4)))
            return true
        }, limit: limit)
        return result
    }
```
2. `submodules/Postbox/Sources/Postbox.swift`, `Transaction`, after
   `public func getTopPeerMessageIndex(peerId: PeerId) -> MessageIndex?`:
```swift
    public func getTopPeerMessageIndex(peerId: PeerId) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox?.getTopPeerMessageIndex(peerId: peerId)
    }

    /// The ids of the messages of `peerId` stored in `namespace` with an id inside `range`, read from the id
    /// index, so in id order (not timestamp order): lowest first, or highest first with `fromUpperBound`. At
    /// most `limit` ids; `limit <= 0` returns every one.
    public func messageIdsInRange(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool = false) -> [MessageId] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: fromUpperBound)
    }
```
3. `ResetState.swift`, between the imports and the reset's doc comment: two private structs and one private
   function, `confirmResetGhostTail`, which calls the shared rule (Edit 7):
```swift
internal import TelegramApi

/// The ghost tail of a reset (spec section 3 point 3), confirmed before the reset's transaction: the server's
/// answer for the candidates, and the `stableVersion` each had when it was read. The transaction applies the
/// answer only to a candidate still at that version, so a newer write wins.
private struct ResetGhostTail {
    let confirmation: StoredMessageConfirmation
    let versions: [MessageId: UInt32]
}

/// What the reset's transaction writes from the network.
private struct FetchedAccountReset {
    let chats: FetchedChatList
    let ghostTail: ResetGhostTail?
}

/// Confirms the reset's ghost tail with the server before the reset's transaction. The candidates are the
/// stored Cloud messages above each fetched dialog's top message, by the rule the chat-list hole fill shares
/// (`storedCloudMessagesAboveTopMessages`). The reset stores the top messages with `.UpperHistoryBlock`, which
/// removes the hole from them upward, so a candidate deleted during the gap would be shown at once and become
/// the chat-list preview. Channels are asked with the page's access hashes (`knownPeers`), which the
/// transaction stores only later. `confirmStoredMessages` retries until it gets an answer. With no candidates,
/// the normal case, it sends nothing and returns nil.
private func confirmResetGhostTail(postbox: Postbox, network: Network, accountPeerId: PeerId, fetchedChats: FetchedChatList) -> Signal<ResetGhostTail?, NoError> {
    return postbox.transaction { transaction -> (ids: [MessageId], versions: [MessageId: UInt32]) in
        return storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats)
    }
    |> mapToSignal { candidates -> Signal<ResetGhostTail?, NoError> in
        if candidates.ids.isEmpty {
            return .single(nil)
        }
        Logger.shared.log("State", "account reset: confirming \(candidates.ids.count) stored message(s) above the fetched top messages")
        return confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), ids: candidates.ids, knownPeers: fetchedChats.peers)
        |> map { confirmation -> ResetGhostTail? in
            return ResetGhostTail(confirmation: confirmation, versions: candidates.versions)
        }
    }
}

/// The account reset after `updates.differenceTooLong`
```
4. `ResetState.swift`, step 1's result type: `|> mapToSignal { fetchedChats -> Signal<FetchedAccountReset, NoError> in`.
5. `ResetState.swift`, end of step 1 and start of step 2:
```swift
            return .complete()
        }
        return confirmResetGhostTail(postbox: postbox, network: network, accountPeerId: accountPeerId, fetchedChats: fetchedChats)
        |> map { ghostTail -> FetchedAccountReset in
            return FetchedAccountReset(chats: fetchedChats, ghostTail: ghostTail)
        }
    }
    |> mapToSignal { fetched -> Signal<Never, NoError> in
        let fetchedChats = fetched.chats
        return withResolvedAssociatedMessages(
```
6. `ResetState.swift`, in the transaction, after both stores and before the read states are reset (old: the
   `.UpperHistoryBlock` line, the `.Random` line and `resetIncomingReadStates`, which occur once in this file; the
   same lines in `Holes.swift` are another file):
```swift
            let _ = transaction.addMessages(fetchedChats.storeMessages, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(additionalMessages, location: .Random)
            if let ghostTail = fetched.ghostTail {
                // After both stores, at the same point as the chat-list hole fill: a candidate either store wrote
                // again has a new version and is left alone, so the newer write wins. Before the read states are
                // reset, so the server's read counts win over what the deletions adjust. A candidate the server no
                // longer has is deleted as a received deletion deletes it; one it still has is stored fresh.
                applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: ghostTail.confirmation, versions: ghostTail.versions)
            }
            transaction.resetIncomingReadStates(fetchedChats.readStates)
```
7. `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift` (created by CONF), anchored on the file's
   last two lines (`    return deletedIds\n}\n`): appends the shared rule.
```swift
    return deletedIds
}

/// The ghost tail of a fetched chat-list page (spec section 3 point 3), the one rule the account reset and
/// the chat-list hole fill share: for each chat the page carries, the stored Cloud messages whose ids are
/// above the chat's top message, with the `stableVersion` each is stored at (for
/// `applyStoredMessageConfirmation`).
///
/// A chat's top is the higher of its dialog's `top_message` (`topMessageIds`) and the highest Cloud id the
/// page stores for it (`storeMessages`, which also carries the archived dialogs `fetchChatList` fetches
/// without merging their `topMessageIds`). A dialog with `top_message == 0` has neither, so it has no
/// candidates. Private chats, basic groups and channels only. Read by id (`messageIdsInRange`), not by
/// timestamp: an imported message has a new id and an old date. Read before the transaction that stores the
/// page; the candidates are confirmed with `confirmStoredMessages` in between. Usually there are none, and
/// then nothing is requested.
func storedCloudMessagesAboveTopMessages(transaction: Transaction, fetchedChats: FetchedChatList) -> (ids: [MessageId], versions: [MessageId: UInt32]) {
    var topIds: [PeerId: MessageId.Id] = [:]
    for (peerId, messageId) in fetchedChats.topMessageIds where messageId.namespace == Namespaces.Message.Cloud {
        topIds[peerId] = max(topIds[peerId] ?? messageId.id, messageId.id)
    }
    for message in fetchedChats.storeMessages {
        if case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud {
            topIds[id.peerId] = max(topIds[id.peerId] ?? id.id, id.id)
        }
    }

    // `messageIdsInRange` returns ascending ids, lowest first, at most `limit`; a full page continues
    // from its last id. The page size stays an explicit Int32-sized value: `SqliteValueBox` binds the
    // limit as `Int32(limit)`.
    let pageLimit = 1000
    var ids: [MessageId] = []
    var versions: [MessageId: UInt32] = [:]
    for peerId in topIds.keys.sorted() {
        guard let topId = topIds[peerId] else {
            continue
        }
        if peerId.namespace != Namespaces.Peer.CloudUser && peerId.namespace != Namespaces.Peer.CloudGroup && peerId.namespace != Namespaces.Peer.CloudChannel {
            continue
        }
        var lowerBound = topId
        while lowerBound < Int32.max {
            let page = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: (lowerBound + 1) ... Int32.max, limit: pageLimit)
            for id in page {
                if let message = transaction.getMessage(id) {
                    ids.append(id)
                    versions[id] = message.stableVersion
                }
            }
            guard page.count >= pageLimit, let last = page.last, last.id > lowerBound else {
                break
            }
            lowerBound = last.id
        }
    }
    return (ids, versions)
}
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/ResetGhostTailTests.swift` (uses RC's `startAccountReset`). The
channel test's page carries access hash 2 while `seedChannel` stores 1, so its payload assertion proves the reset
passes `knownPeers`:
```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The ghost tail of the account reset (spec section 3 point 3): stored Cloud messages above a fetched dialog's
/// top message are confirmed with the server before the reset's transaction. One the server no longer has is
/// deleted; one it still has is stored fresh; with none above the top nothing is asked. Until the fix such a
/// message stayed outside every hole, visible at once and the chat-list preview.
final class ResetGhostTailTests: StateSyncTestCase {
    /// The reset's dialogs page: one chat with user `userId` whose top message is `topMessage`.
    private func userDialogs(_ userId: Int64, topMessage: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(userId), topMessage: topMessage)],
            messages: [StateSyncApi.privateMessage(id: topMessage, peerUserId: userId, fromUserId: userId, date: self.baseDate + topMessage, text: "top")],
            users: [StateSyncApi.user(id: userId, firstName: "U\(userId)")]
        )
    }

    /// The reset's dialogs page: broadcast channel `channelId` at `pts` whose top post is `topMessage`, with
    /// `accessHash` (`seedChannel` stores 1).
    private func channelDialogs(_ channelId: Int64, topMessage: Int32, pts: Int32, accessHash: Int64 = 1) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: topMessage, pts: pts)],
            messages: [StateSyncApi.channelPost(id: topMessage, channelId: channelId, date: self.baseDate + topMessage)],
            chats: [StateSyncApi.broadcastChannel(id: channelId, accessHash: accessHash, title: "C\(channelId)")]
        )
    }

    private func storedTopId(_ peerId: PeerId) -> MessageId? {
        return self.fixture.transaction { transaction -> MessageId? in
            return transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud)
        } ?? nil
    }

    /// A stored private message above the dialog's top that messages.getMessages no longer returns is deleted
    /// in the reset's transaction; the top message becomes the chat's newest again.
    func testResetDeletesAStoredMessageAboveTheTopThatTheServerNoLongerHas() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "deleted during the gap")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))
        self.startAccountReset(dialogs: self.userDialogs(200, topMessage: 10))

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 5, "log: \(names)")
        XCTAssertEqual(names.first, Name.getDifference)
        XCTAssertEqual(Set(names.dropFirst().prefix(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertEqual(Array(names.suffix(2)), [Name.messagesGetMessages, Name.getDifference])
        if let request = self.server.requests.first(where: { $0.name == Name.messagesGetMessages }) {
            XCTAssertEqual(request.payload, Api.functions.messages.getMessages(id: [Api.InputMessage.inputMessageID(.init(id: 11))]).1.makeData(), "arguments: \(request.arguments)")
        }
        XCTAssertNil(self.fixture.message(self.messageId(user, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
        XCTAssertEqual(self.storedTopId(user), self.messageId(user, 10))
    }

    /// A stored message above the top that the server still has (it arrived while the dialogs request was in
    /// flight, say) is kept, and the fresh copy is stored.
    func testResetKeepsAndRefreshesAStoredMessageAboveTheTopThatTheServerStillHas() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 12, timestamp: self.baseDate + 12, authorId: user, text: "stale")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages(
            [StateSyncApi.privateMessage(id: 12, peerUserId: 200, fromUserId: 200, date: self.baseDate + 12, text: "fresh")],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )))
        self.startAccountReset(dialogs: self.userDialogs(200, topMessage: 10))

        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.filter { $0 == Name.messagesGetMessages }.count, 1, "log: \(names)")
        XCTAssertEqual(self.fixture.message(self.messageId(user, 12))?.text, "fresh")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
        XCTAssertEqual(self.storedTopId(user), self.messageId(user, 12))
    }

    /// A channel's candidate is confirmed with channels.getMessages, with the access hash of the page the reset
    /// just fetched (stored only by the reset's transaction), and deleted when it is gone.
    func testResetDeletesAChannelPostAboveTheTopThatTheServerNoLongerHas() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 20)
        self.fixture.storeMessage(peerId: channel, id: 21, timestamp: self.baseDate + 21, authorId: nil, text: "deleted during the gap")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 50, [])))
        self.startAccountReset(dialogs: self.channelDialogs(300, topMessage: 20, pts: 50, accessHash: 2))

        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 5, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.channelsGetMessages }.count, 1, "log: \(names)")
        XCTAssertFalse(names.contains(Name.messagesGetMessages))
        if let request = self.server.requests.first(where: { $0.name == Name.channelsGetMessages }) {
            XCTAssertEqual(request.payload, Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: 300, accessHash: 2)), id: [Api.InputMessage.inputMessageID(.init(id: 21))]).1.makeData(), "the page's access hash, not the stored 1: \(request.arguments)")
        }
        XCTAssertNil(self.fixture.message(self.messageId(channel, 21)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 20)))
    }

    /// With nothing stored above any fetched top message, the normal case, the reset asks nothing extra.
    func testResetWithNothingAboveTheTopAsksNothing() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate + 9, authorId: user, text: "older")
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.startAccountReset(dialogs: self.userDialogs(200, topMessage: 10))

        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertFalse(names.contains(Name.messagesGetMessages))
        XCTAssertFalse(names.contains(Name.channelsGetMessages))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
    }

    /// A candidate written again while its confirmation is in flight (an edit that arrived meanwhile) is left
    /// alone, even though the answer no longer has it: the newer write wins.
    func testResetLeavesACandidateThatChangedWhileItWasBeingConfirmed() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "before")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.messagesGetMessages, .hold)
        self.startAccountReset(dialogs: self.userDialogs(200, topMessage: 10))

        XCTAssertTrue(self.server.waitForRequest(Name.messagesGetMessages))
        self.fixture.storeMessage(peerId: user, id: 11, timestamp: self.baseDate + 11, authorId: user, text: "edited", location: .Random)
        XCTAssertTrue(self.server.release(Name.messagesGetMessages, with: .result(StateSyncApi.messages([]))))

        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.message(self.messageId(user, 11))?.text, "edited")
    }

    /// The Postbox read the candidate search uses: the stored ids of one chat inside an id range, in id order
    /// (not timestamp order), from either end, with a limit.
    func testMessageIdsInRangeReadsTheIdIndex() {
        let user = self.seedUserChat(200)
        let other = self.seedUserChat(201)
        // Id 9 is the oldest message by date, as an imported one is.
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate - 100, authorId: user, text: "imported")
        self.fixture.storeMessage(peerId: user, id: 3, timestamp: self.baseDate, authorId: user, text: "a")
        self.fixture.storeMessage(peerId: user, id: 5, timestamp: self.baseDate + 1, authorId: user, text: "b")
        self.fixture.storeMessage(peerId: other, id: 4, timestamp: self.baseDate + 2, authorId: other, text: "another chat")

        let read = self.fixture.transaction { transaction -> [[Int32]] in
            return [
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Cloud, range: 1 ... 100, limit: 0).map { $0.id },
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Cloud, range: 5 ... 9, limit: 0).map { $0.id },
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Cloud, range: 1 ... 100, limit: 2).map { $0.id },
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Cloud, range: 1 ... 100, limit: 2, fromUpperBound: true).map { $0.id },
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Cloud, range: 6 ... 8, limit: 0).map { $0.id },
                transaction.messageIdsInRange(peerId: user, namespace: Namespaces.Message.Local, range: 1 ... 100, limit: 0).map { $0.id }
            ]
        }
        XCTAssertEqual(read, [[3, 5, 9], [5, 9], [3, 5], [9, 5], [], []])
    }
}
```

### Expected RED (tests applied, production not)

The test target does not compile: `value of type 'Transaction' has no member 'messageIdsInRange'` (in
`testMessageIdsInRangeReadsTheIdIndex`). Without that test the others would show: deletion tests
`XCTAssertEqual failed: ("4") is not equal to ("5")` and `XCTAssertNil failed` on the ghost; the refresh test
`("Optional("stale")") is not equal to ("Optional("fresh")")`; the in-flight edit test `XCTAssertTrue failed` on
`waitForRequest(Name.messagesGetMessages)`. `testResetWithNothingAboveTheTopAsksNothing` passes before and after (it
pins "no extra request").

Apply with the applier, from the worktree root:

```sh
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RG --check
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RG --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect the RED below
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RG --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green
```

`RG --check` needs CONF's `--prod` applied first: Edit 7 appends to the file CONF creates.

## Expected count

+6 tests (5 reset tests, 1 Postbox read test). Executed 387 → 393 in plan order (CONF, RS, RB, RC before it).

## Risks

- **Postbox changed**: also run `//submodules/Postbox:PostboxTests` (`Make.py test --target`, see CLAUDE.md);
  `run-make.sh` runs only TelegramCoreTests.
- Depends on CONF's semantics: candidates are touched only at their recorded `stableVersion` (the in-flight edit
  test pins it end to end); channel candidates go through `channels.getMessages` with `knownPeers`' hash first; the
  deletion test's payload assert expects `messages.getMessages(id: [.inputMessageID(11)])`.
- `confirmStoredMessages` retries every error except `CHANNEL_PRIVATE`/`CHANNEL_INVALID`, so another permanent
  error on a fetched dialog's channel still holds the reset (the C5 class, by rule 1). The stale-hash case is gone:
  the page's own hash is used.
- **Shared rule, two callers.** LF calls `storedCloudMessagesAboveTopMessages` from this task. Changing the rule
  changes both; LF's tests (`ChatListHoleFillTests`) cover it through the chat-list fill.
- **Cost of the shared rule** on the normal path: one `messageIdsInRange` seek per fetched chat (about 100 at a
  reset), returning nothing. The draft skipped the seek when `getTopPeerMessageId` was not above the top; one seek is
  the same order of cost.
- `getMessage` renders each candidate fully; candidates are few.
- `messagesRemovedContext` (deletion animations) is not told about ghost deletions; the reset has no handle on it.
- No test pins the apply point against a reply target that is also a candidate (it needs a cross-chat reply to a
  message above that chat's top); the version check that decides it is pinned by CONF and by the in-flight edit test.

## Commit message

```
TelegramCore: the account reset confirms messages above its top messages

A message deleted during a differenceTooLong gap whose id is above its
chat's new top message sat outside every hole: shown at once and used
as the chat-list preview. The reset now reads the stored Cloud ids above
each fetched top message (new Transaction.messageIdsInRange, by id, and
storedCloudMessagesAboveTopMessages, the rule the chat-list hole fill
shares), confirms them with getMessages before its transaction, asking
channels with the page's access hashes, and in that transaction, after
storing the page, deletes the ones the server no longer has and re-stores
the others, skipping any written meanwhile. With none, nothing is sent.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
