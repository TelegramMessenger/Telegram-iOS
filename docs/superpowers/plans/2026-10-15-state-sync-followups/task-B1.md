# Task B1: an archived dialog that comes back with top_message 0 gets its ghost tail confirmed

Area B (reset, chat list, deletion events). Machine-readable edits: `tasks-B.json`, id `B1`. Source item:
`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, "Archived dialogs cleared elsewhere".

Independent of B2 and B3 (all three apply in any order; checked). Edits only `FetchChatList.swift` and
`StoredMessageConfirmation.swift` (inside `storedCloudMessagesAboveTopMessages`, not at the end of the file, where area
D appends its helper), and adds one test file.

## Goal

The account reset and the root chat-list hole fill fetch a `.general` page. When that page references the archive
(a `dialogFolder` entry), `fetchChatList` also fetches the archive's first page. An archived dialog on that page whose
`top_message` is 0 (its history was cleared on another device, the chat kept) must have its whole stored history
confirmed, as a root dialog with `top_message` 0 already has since ff4449bf7d. Today it keeps its stale history, with
its cleared last message as the chat-list preview, until the archive's own `.group` page is fetched.

The fix is the pair the followups name, and both halves are needed:
1. merge the archived dialogs' `topMessageIds` into the fetched list;
2. let the top-0 rule loop over `chatPeerIds` plus the keys of `peerGroupIds`.

Looping without the merge would treat an archived dialog whose top message the page does not carry as top 0, and
confirm (possibly delete) its whole history.

## Today (HEAD 2ffe3d39aa)

- `FetchChatList.swift:374-388`, the folder loop of `fetchChatList`: for each fetched archive page it writes
  `peerGroupIds[peerId] = groupId` for the page's dialogs (`:375-377`), and merges peers, notification settings, read
  states, tag summaries, channel states and `storeMessages` (`:387`). It does not merge `folderChats.topMessageIds`.
- `FetchChatList.swift:413`: `chatPeerIds` is `parsedRemoteChats.itemIds + (pinnedItemIds ?? [])`. The archived
  dialogs of a `.general` page are only in `peerGroupIds`.
- `FetchedChatList.topMessageIds` (`FetchChatList.swift:229`) has exactly one reader:
  `storedCloudMessagesAboveTopMessages` (`StoredMessageConfirmation.swift:371`). Checked with
  `grep -rn topMessageIds submodules/TelegramCore/Sources`. The other hits are unrelated locals in
  `SyncResolve.swift:902`, `ChatListFiltering.swift:909` and `QuickReplyMessages.swift:171`.
  `ChatListForumThreadsTests.swift:71` builds a `FetchedChatList` with `topMessageIds: [:]`, which is unaffected.
- `StoredMessageConfirmation.swift:369-412`, `storedCloudMessagesAboveTopMessages`:
  - a chat's top is the max of `topMessageIds` (`:371-373`) and the highest Cloud id in `storeMessages` (`:374-378`);
  - the top-0 default loops over `fetchedChats.chatPeerIds` only (`:379-382`);
  - its doc says so (`:364-365`: "Archived dialogs of a `.general` page are not covered").
- What this means for an archived dialog of a `.general` page:
  - if its top message parsed, the top comes from `storeMessages`, and the ghost tail above it is already confirmed;
  - if its `top_message` is 0, it has no entry and is not in `chatPeerIds`, so it gets no candidates;
  - if its top message is missing from the page, it also has no entry, so it gets no candidates.
- The reset (`ResetState.swift:165-171`) and the root fill (`Holes.swift:1446-1452`) put those dialogs into
  `.group(1)` by `peerGroupIds`. Both callers read the candidates through the one shared rule.

## Design

- **Merge in `fetchChatList`**: `topMessageIds.merge(folderChats.topMessageIds, uniquingKeysWith: { _, updated in
  updated })` in the folder loop, the same shape as every other merge there. A peer is never both a root dialog and an
  archived one, so the uniquing closure is never consulted in practice.
- **Loop over both lists**: `for peerId in fetchedChats.chatPeerIds + Array(fetchedChats.peerGroupIds.keys) where
  topIds[peerId] == nil`. A peer in both lists (a `.group` page lists its dialogs in both) is set to 0 once; the
  `where` skips the second visit.
- **Doc comments**: `storedCloudMessagesAboveTopMessages` no longer says archived dialogs are not covered.
  `FetchedChatList.topMessageIds` gets a doc comment naming what it holds and its one reader.
- **Rejected:**
  - Adding the archived dialogs to `chatPeerIds`. Both callers use `chatPeerIds` for root-list inclusion, so that
    would move archived chats to the root list.
  - The loop alone, without the merge: it reads an archived dialog whose top message the page does not carry as
    top 0. Test 2 pins this.
  - Fetching the archive's whole list. That is the archive's own `.group` page, unchanged.
- **Cost**: as before, one `messageIdsInRange` seek per archived dialog of the page (at most 32, the archive page's
  limit), and a confirmation request only when candidates exist. A top-0 archived dialog confirms its whole stored
  history, uncapped, like a top-0 root dialog (accepted by the owner).

## Edits

1. `FetchChatList.swift`, struct `FetchedChatList`: the anchor is `    var storeMessages: [StoreMessage]\n    var
   topMessageIds: [PeerId: MessageId]\n`. A three-line doc comment is inserted above `topMessageIds`.
2. `FetchChatList.swift`, the folder loop: the anchor is the loop's last two lines
   (`channelStates.merge(folderChats.channelStates, …)` and `storeMessages.append(contentsOf:
   folderChats.storeMessages)`) plus its closing brace. The `topMessageIds.merge(folderChats.topMessageIds, …)` line
   is appended, with a two-line comment.
3. `StoredMessageConfirmation.swift`, doc comment of `storedCloudMessagesAboveTopMessages`: the anchor is
   HEAD `:359-365`, from "/// A chat's top is the higher" through "…Read by id (`messageIdsInRange`), not by". It is
   rewritten to name `chatPeerIds` and `peerGroupIds` as the page's dialogs. The archived-dialog sentence becomes the
   reason for the merge. The next line ("/// timestamp: …") is untouched.
4. `StoredMessageConfirmation.swift`, the top-0 loop (HEAD `:379-382`): it now iterates `fetchedChats.chatPeerIds +
   Array(fetchedChats.peerGroupIds.keys)`, and the comment line is extended.
5. New test file `submodules/TelegramCore/Tests/StateSync/ArchivedDialogGhostTailTests.swift` (full code in
   `tasks-B.json`, `B1.newTestFiles[0]`).

## Tests

`ArchivedDialogGhostTailTests` (new file, `StateSyncTestCase`). Private helpers:
- `archiveFolderDialog(peer:)`: `Api.Dialog.dialogFolder` for folder 1. Its `.init`s are in `public extension`s
  of the generated code, so they are visible to the test target.
- `rootPageReferencingTheArchive(peer:)`: a root page whose only entry is that folder.
- `emptyPinnedDialogs()`.
- `startAccountResetWithArchive(root:archive:)`: like `startAccountReset(dialogs:)`, but it registers two one-shot
  `messages.getDialogs` answers, root then archive. `fetchChatList` sends the archive request only after the root
  page (and the pinned chats) answered, so the order is deterministic. `startAccountReset` cannot be used:
  - it registers one page and starts at once, so an archive answer registered after it could arrive too late;
  - an archive answer registered before it would answer the root request.

| Test | Before B1 prod | After |
|---|---|---|
| `testResetConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage`. Archive page: user 201 with top 0 (stored 5, 6); user 203 with top 12, carried by the page (stored 11, 12). | RED | 6 requests; the last two are `messages.getMessages([5, 6])` and `getDifference`; 5 and 6 deleted; 11 kept; 12 holds the page's copy; pts 999 |
| `testResetLeavesAnArchivedDialogWhoseTopMessageThePageDoesNotCarry`. Archive page: user 202 with top 10, not carried (stored 9, 10). `messages.getMessages` is answered `always`, so a regression deletes instead of stalling. | green | green: 5 requests, no `messages.getMessages`, 9 and 10 kept. It fails only for a loop without the merge. |
| `testRootChatListFillConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage`. `fetchChatListHole(.root)` with the root page referencing the archive; archive page: user 201 with top 0 (stored 5, 6). | RED | 4 requests, the last `messages.getMessages([5, 6])`; 5 and 6 deleted |

Request order in the reset tests: `getDifference`, then `getDialogs` (root) and `getPinnedDialogs` in either order,
then `getDialogs` (archive), then `messages.getMessages` (test 1 only), then `getDifference`.

**Expected RED** (tests applied, B1 production not; the file uses no new symbol, so the target compiles):
- `testResetConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage`:
  - `XCTAssertEqual failed: ("5") is not equal to ("6") - log: [updates.getDifference, messages.getDialogs,
    messages.getPinnedDialogs, messages.getDialogs, updates.getDifference]` (the two middle names may be swapped);
  - `XCTAssertEqual failed: ("["messages.getDialogs", "updates.getDifference"]") is not equal to
    ("["messages.getMessages", "updates.getDifference"]")`;
  - `XCTAssertNil failed` twice (messages 5 and 6). The payload check is skipped, because there is no
    `messages.getMessages` request.
- `testRootChatListFillConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage`:
  - `XCTAssertEqual failed: ("3") is not equal to ("4")`;
  - `XCTAssertEqual failed: ("Optional("messages.getDialogs")") is not equal to ("Optional("messages.getMessages")")`;
  - `XCTAssertNil failed` twice.
- `testResetLeavesAnArchivedDialogWhoseTopMessageThePageDoesNotCarry` passes, before and after.

After the production edits all three pass. No existing test changes: none pages a `dialogFolder`.

## Full code (added by the cross-area check)

Generated verbatim from `tasks-B.json`, entry `B1`; `apply_task.py` applies exactly this. Each replacement swaps its `old` text (which occurs exactly once in the file) for its `new` text.

### New test file `submodules/TelegramCore/Tests/StateSync/ArchivedDialogGhostTailTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The ghost tail of the archived dialogs a `.general` chat-list page brings along (followups, "Archived dialogs
/// cleared elsewhere"). A root page that references the archive makes `fetchChatList` fetch the archive's first page
/// too (a second `messages.getDialogs`, folder_id 1, sent once the root page and the pinned chats have answered), and
/// its dialogs are listed only in `peerGroupIds`. Until the fix their `top_message` was not merged into
/// `topMessageIds` and the top-0 rule of `storedCloudMessagesAboveTopMessages` looped over `chatPeerIds` alone, so an
/// archived dialog that came back with `top_message == 0` (its history cleared on another device, the chat kept) got
/// no candidates and kept its stale history, its cleared last message as the preview, until the archive's own page
/// was fetched.
final class ArchivedDialogGhostTailTests: StateSyncTestCase {
    /// The root list's first hole, at a `Namespaces.Peer.Empty` index, as the seed configuration and the reset add it.
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    /// `dialogFolder#71bd134c` for the archive (folder 1). `parseDialogs` reads only the folder's id and its muted
    /// counters; `peer` is a chat in the folder.
    private func archiveFolderDialog(peer: Api.Peer) -> Api.Dialog {
        return .dialogFolder(.init(flags: 0, folder: .folder(.init(flags: 0, id: 1, title: "Archived Chats", photo: nil)), peer: peer, topMessage: 0, unreadMutedPeersCount: 0, unreadUnmutedPeersCount: 0, unreadMutedMessagesCount: 0, unreadUnmutedMessagesCount: 0))
    }

    /// A root page whose only entry is the archive, so `fetchChatList` also fetches the archive's first page.
    private func rootPageReferencingTheArchive(peer: Api.Peer) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(dialogs: [self.archiveFolderDialog(peer: peer)])
    }

    /// The messages.getPinnedDialogs answer: no pinned chats.
    private func emptyPinnedDialogs() -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))
    }

    /// Builds the manager and starts a poll cycle that resets the account, as `startAccountReset` does, with two
    /// chat-list pages: `root` answers the reset's messages.getDialogs and `archive` the archive's, which
    /// `fetchChatList` sends only after the root page has answered, so the two one-shot answers are used in that
    /// order. (`startAccountReset` registers one page and starts at once: an archive answer registered after it
    /// could arrive late, and one registered before it would answer the root request.)
    private func startAccountResetWithArchive(root: Api.messages.Dialogs, archive: Api.messages.Dialogs) {
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(root))
        self.server.on(Name.getDialogs, .result(archive))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()
    }

    /// An archived dialog whose top_message is 0 has top 0: both of its stored messages are confirmed with one
    /// messages.getMessages, the server has neither, and the reset's transaction deletes both. The other archived
    /// dialog, whose top message (12) the archive's page carries, is unaffected: nothing is stored above its top, so
    /// none of its ids is asked about and both of its messages stay.
    func testResetConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage() {
        let cleared = self.seedUserChat(201)
        let kept = self.seedUserChat(203)
        self.fixture.storeMessage(peerId: cleared, id: 5, timestamp: self.baseDate + 5, authorId: cleared, text: "cleared")
        self.fixture.storeMessage(peerId: cleared, id: 6, timestamp: self.baseDate + 6, authorId: cleared, text: "cleared")
        self.fixture.storeMessage(peerId: kept, id: 11, timestamp: self.baseDate + 11, authorId: kept, text: "older")
        self.fixture.storeMessage(peerId: kept, id: 12, timestamp: self.baseDate + 12, authorId: kept, text: "top")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))
        self.startAccountResetWithArchive(
            root: self.rootPageReferencingTheArchive(peer: StateSyncApi.peerUser(201)),
            archive: StateSyncApi.dialogs(
                dialogs: [
                    StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 0),
                    StateSyncApi.dialog(peer: StateSyncApi.peerUser(203), topMessage: 12)
                ],
                messages: [StateSyncApi.privateMessage(id: 12, peerUserId: 203, fromUserId: 203, date: self.baseDate + 12, text: "top")],
                users: [StateSyncApi.user(id: 201, firstName: "U201"), StateSyncApi.user(id: 203, firstName: "U203")]
            )
        )

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 6, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.getDialogs }.count, 2, "the root page and the archive's: \(names)")
        XCTAssertEqual(Array(names.suffix(2)), [Name.messagesGetMessages, Name.getDifference], "log: \(names)")
        if let request = self.server.requests.first(where: { $0.name == Name.messagesGetMessages }) {
            XCTAssertEqual(request.payload, Api.functions.messages.getMessages(id: [Api.InputMessage.inputMessageID(.init(id: 5)), Api.InputMessage.inputMessageID(.init(id: 6))]).1.makeData(), "only the cleared archived dialog's messages: \(request.arguments)")
        }
        XCTAssertNil(self.fixture.message(self.messageId(cleared, 5)))
        XCTAssertNil(self.fixture.message(self.messageId(cleared, 6)))
        XCTAssertNotNil(self.fixture.message(self.messageId(kept, 11)))
        XCTAssertEqual(self.fixture.message(self.messageId(kept, 12))?.text, "top")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 999)
    }

    /// The archive's page names an archived dialog's top message (10) but does not carry it. The dialog's top still
    /// comes from its `top_message`, merged into `topMessageIds`, so nothing is stored above it and nothing is
    /// asked. Green before the fix and after it. It fails if the top-0 rule covers the archived dialogs without
    /// their tops being merged: that reads this dialog as top 0 and confirms (here: deletes) its whole history.
    func testResetLeavesAnArchivedDialogWhoseTopMessageThePageDoesNotCarry() {
        let user = self.seedUserChat(202)
        self.fixture.storeMessage(peerId: user, id: 9, timestamp: self.baseDate + 9, authorId: user, text: "older")
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.fixture.seedAccount(state: self.state(pts: 100))
        // Answered rather than held, so such a regression deletes both messages and fails below instead of stalling.
        self.server.always(Name.messagesGetMessages, { _ in .result(StateSyncApi.messages([])) })
        self.startAccountResetWithArchive(
            root: self.rootPageReferencingTheArchive(peer: StateSyncApi.peerUser(202)),
            archive: StateSyncApi.dialogs(
                dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(202), topMessage: 10)],
                messages: [],
                users: [StateSyncApi.user(id: 202, firstName: "U202")]
            )
        )

        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 5, "log: \(names)")
        XCTAssertFalse(names.contains(Name.messagesGetMessages), "log: \(names)")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 9)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
    }

    /// The chat-list hole fill shares the rule: filling the root list's first hole fetches the archive's page too,
    /// and an archived dialog with top_message 0 there has its stored history confirmed and deleted.
    func testRootChatListFillConfirmsTheStoredHistoryOfAnArchivedDialogWithoutATopMessage() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(201)
        self.fixture.storeMessage(peerId: user, id: 5, timestamp: self.baseDate + 5, authorId: user, text: "cleared")
        self.fixture.storeMessage(peerId: user, id: 6, timestamp: self.baseDate + 6, authorId: user, text: "cleared")
        self.server.on(Name.getDialogs, .result(self.rootPageReferencingTheArchive(peer: StateSyncApi.peerUser(201))))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 0)],
            messages: [],
            users: [StateSyncApi.user(id: 201, firstName: "U201")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(self.emptyPinnedDialogs()))
        self.server.on(Name.messagesGetMessages, .result(StateSyncApi.messages([])))

        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished), true, "the fill did not complete")

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertEqual(names.filter { $0 == Name.getDialogs }.count, 2, "the root page and the archive's: \(names)")
        XCTAssertEqual(names.last, Name.messagesGetMessages, "log: \(names)")
        if let request = self.server.requests.first(where: { $0.name == Name.messagesGetMessages }) {
            XCTAssertEqual(request.payload, Api.functions.messages.getMessages(id: [Api.InputMessage.inputMessageID(.init(id: 5)), Api.InputMessage.inputMessageID(.init(id: 6))]).1.makeData(), "arguments: \(request.arguments)")
        }
        XCTAssertNil(self.fixture.message(self.messageId(user, 5)))
        XCTAssertNil(self.fixture.message(self.messageId(user, 6)))
    }
}
```

### Production replacement 1 in `submodules/TelegramCore/Sources/State/FetchChatList.swift`

Old:

```swift
    var storeMessages: [StoreMessage]
    var topMessageIds: [PeerId: MessageId]
```

New:

```swift
    var storeMessages: [StoreMessage]
    /// The top message of every fetched dialog whose `top_message` is not 0: the page's own, the pinned ones and,
    /// on a `.general` page, the archived ones fetched from the folders it references. Read only by the ghost-tail
    /// rule (`storedCloudMessagesAboveTopMessages`).
    var topMessageIds: [PeerId: MessageId]
```

### Production replacement 2 in `submodules/TelegramCore/Sources/State/FetchChatList.swift`

Old:

```swift
                        channelStates.merge(folderChats.channelStates, uniquingKeysWith: { _, updated in updated })
                        storeMessages.append(contentsOf: folderChats.storeMessages)
                    }
```

New:

```swift
                        channelStates.merge(folderChats.channelStates, uniquingKeysWith: { _, updated in updated })
                        storeMessages.append(contentsOf: folderChats.storeMessages)
                        // The archived dialogs are listed only in `peerGroupIds`; with their tops merged, the
                        // ghost-tail rule knows the top of one whose top message the page does not carry.
                        topMessageIds.merge(folderChats.topMessageIds, uniquingKeysWith: { _, updated in updated })
                    }
```

### Production replacement 3 in `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift`

Old:

```swift
/// A chat's top is the higher of its dialog's `top_message` (`topMessageIds`) and the highest Cloud id the
/// page stores for it (`storeMessages`, which also carries the archived dialogs `fetchChatList` fetches
/// without merging their `topMessageIds`). A dialog of `chatPeerIds` with neither (`top_message == 0`: its
/// history was cleared elsewhere and the chat kept; also a collapsed community item, under whose id nothing is
/// stored, so its read is empty) has top 0, so every stored Cloud message of the chat is a candidate, read and
/// confirmed like any other. Archived dialogs of a `.general` page are not covered (their `top_message` is not
/// merged); the archive's own `.group` page covers them when it is fetched. Private chats, basic groups and channels only. Read by id (`messageIdsInRange`), not by
```

New:

```swift
/// A chat's top is the higher of its dialog's `top_message` (`topMessageIds`) and the highest Cloud id the
/// page stores for it (`storeMessages`). A dialog of the page with neither (`top_message == 0`: its history was
/// cleared elsewhere and the chat kept; also a collapsed community item, under whose id nothing is stored, so its
/// read is empty) has top 0, so every stored Cloud message of the chat is a candidate, read and confirmed like any
/// other. The dialogs of the page are `chatPeerIds` and the keys of `peerGroupIds`, which also lists the archived
/// dialogs a `.general` page fetches from the folders it references (they are not in `chatPeerIds`; their
/// `top_message` is in `topMessageIds`, so one whose top message the page does not carry is not taken for top 0).
/// Private chats, basic groups and channels only. Read by id (`messageIdsInRange`), not by
```

### Production replacement 4 in `submodules/TelegramCore/Sources/State/StoredMessageConfirmation.swift`

Old:

```swift
    // A fetched dialog with no top: everything stored is above it.
    for peerId in fetchedChats.chatPeerIds where topIds[peerId] == nil {
        topIds[peerId] = 0
    }
```

New:

```swift
    // A fetched dialog with no top: everything stored is above it. The archived dialogs of a `.general` page are
    // only in `peerGroupIds`.
    for peerId in fetchedChats.chatPeerIds + Array(fetchedChats.peerGroupIds.keys) where topIds[peerId] == nil {
        topIds[peerId] = 0
    }
```

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 456 tests and `//submodules/Postbox:PostboxTests` 208 (441 and 193 at HEAD 2ffe3d39aa).

+3 tests: 2 RED, 1 guard. 441 → 444 on HEAD alone; in plan order, add 3 to the count after area A's last task.

## Risks

- **Every `.general` page now reads the archived dialogs' candidates by their merged tops.** An archived dialog whose
  top message the page omits now gets the ghost-tail check above its declared top, which it did not get before. That
  is the same check a root dialog gets.
- **A top-0 archived dialog confirms its whole stored history.** The confirmation is uncapped, so ceil(N/200)
  sequential requests run before the reset's transaction (accepted by the owner: "uncapped ghost-tail
  confirmation").
- **Reads**: up to 32 extra id-index seeks per `.general` page. There is no extra request when nothing is above a
  top.
- **Composition**: both anchors in `StoredMessageConfirmation.swift` are inside `storedCloudMessagesAboveTopMessages`,
  not its last lines, so area D's appended helper does not collide. If area D rewrites the doc comment of
  `storedCloudMessagesAboveTopMessages` (`:359-365`), re-anchor edit 3 on its new text. The meaning to keep: archived
  dialogs are covered through `peerGroupIds` and the merged tops.
- Owner rules: no new request path; nothing gives up; TelegramCore only (no UIKit, no availability, no public API or
  encoding change; `FetchedChatList` is internal); no queue hop; no `[weak]` capture list.

## Commit message

```
TelegramCore: an archived dialog without a top message gets its ghost tail confirmed

A .general chat-list page fetches the first page of each folder it references,
but those archived dialogs were listed only in peerGroupIds and their
top_message was not merged into topMessageIds. An archived dialog that came
back with top_message 0 (history cleared elsewhere, chat kept) therefore got
no ghost-tail candidates and kept its stale history and preview. The folder
pages' tops are now merged, and the top-0 rule covers peerGroupIds as well
as chatPeerIds, in the reset and the root chat-list fill alike.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
