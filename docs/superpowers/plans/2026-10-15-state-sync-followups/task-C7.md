# Task C7: monoforum history fill test

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C7`.

## Goal

Cover the monoforum half of the forum arm of `fetchMessageHistoryHole` (followups: "`ForumHistoryFillTests` covers
forums, not monoforums (same code arm)").

## Today

- `Sources/State/Holes.swift:1283-1285`: a peer with `isForumOrMonoForum` resolves what the page references
  (`withResolvedAssociatedMessages(resolveThreads: true)`, `:194-367`) before storing the page.
- `Sources/State/Holes.swift:383-411`: a monoforum's whole-chat fill (`.direct(peerId, threadId: nil)`) has no request
  thread and no sub-peer, so it sends `messages.getHistory`.
- `Sources/State/Sync/SyncResolve.swift:242-300`: `resolveForumThreads` asks a monoforum's missing threads with
  `messages.getSavedDialogsByID(flags: 1 << 1, parent_peer, ids: [thread peers])` (`:270-288`), a forum's with
  `messages.getForumTopicsByID`.
- `Sources/ApiUtils/StoreMessage_Telegram.swift:1207-1209, 1259-1261`: a channel message's `saved_peer_id` becomes its
  `threadId` (the user's peer id).
- `Tests/StateSync/ForumHistoryFillTests.swift` covers the forum (C3).

## Design

- Mirror `ForumHistoryFillTests.testForumFillStoresFetchedReplyTargetAndItsPeers` for a supergroup with
  `.isMonoforum`: the page's 11 (thread: user 400) replies to 6, outside the page. Requests in order: getHistory,
  channels.getMessages (`inputMessageReplyTo(11)`), getSavedDialogsByID (`parent_peer` the monoforum,
  `ids: [inputPeerUser(400)]`: both messages are in one thread). The target and its author are stored with the page;
  11's `threadId` is user 400's peer id.
- File-private constants and Api factories, as `ForumHistoryFillTests` does (they are private there).
- Rejected: adding the test to `ForumHistoryFillTests.swift`. A new file needs no anchor in a file other areas may edit.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C7 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C7 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/MonoforumHistoryFillTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getSavedDialogsByID = "messages.getSavedDialogsByID"

/// Api values only these tests need.
private enum MonoforumFillApi {
    /// `message#7600b9d3` in channel `channelId` from user `fromUserId`, in the monoforum thread of user
    /// `savedPeerUserId`: `from_id` flags.8, `saved_peer_id` flags.28, `reply_to` flags.3. The saved peer is the
    /// thread: the message is stored with `threadId` = that user's peer id (StoreMessage_Telegram.swift).
    static func message(id: Int32, channelId: Int64, fromUserId: Int64, savedPeerUserId: Int64, date: Int32, replyToMessageId: Int32? = nil) -> Api.Message {
        var flags: Int32 = (1 << 8) | (1 << 28)
        if replyToMessageId != nil {
            flags |= 1 << 3
        }
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(fromUserId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(channelId), savedPeerId: StateSyncApi.peerUser(savedPeerUserId), fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: replyToMessageId.flatMap { StateSyncApi.replyHeader(toMessageId: $0) }, date: date, message: "text", media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// Answer to `messages.getSavedDialogsByID`: no dialogs.
    static func noSavedDialogs() -> Api.messages.SavedDialogs {
        return .savedDialogs(.init(dialogs: [], messages: [], chats: [], users: []))
    }
}

/// History fills of a monoforum (a channel's direct messages, `TelegramChannel` flag `.isMonoforum`). It shares
/// the forum's arm of `fetchMessageHistoryHole` (`isForumOrMonoForum`): what the page references is resolved
/// BEFORE the page is stored (`withResolvedAssociatedMessages(resolveThreads: true)`, Holes.swift), but its
/// threads are saved-peer dialogs, resolved with `messages.getSavedDialogsByID` instead of
/// `messages.getForumTopicsByID` (`resolveForumThreads`, Sync/SyncResolve.swift). ForumHistoryFillTests covers
/// the forum. No state manager is involved.
final class MonoforumHistoryFillTests: StateSyncTestCase {
    /// C3 for a monoforum. A page holding a reply to a message outside the page fetches the target
    /// (channels.getMessages), then the thread of both (messages.getSavedDialogsByID for the saved peer, user
    /// 400), and stores the target and the users that came with it in the transaction that stores the page.
    func testMonoforumFillStoresFetchedReplyTargetAndResolvesItsThreadFirst() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let monoforumId = StateSyncFixture.channelPeerId(320)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: monoforumId, accessHash: 1, title: "M320", isBroadcast: false).withUpdatedFlags([.isMonoforum]), state: nil)
        let threadUserId = StateSyncFixture.userPeerId(400)
        let targetAuthorId = StateSyncFixture.userPeerId(500)

        // `chats: []` in every answer: a chat there would be merged over the stored monoforum
        // (AccumulatedPeers(transaction:chats:users:)) and stored by the fill.
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 20, [
            MonoforumFillApi.message(id: 11, channelId: 320, fromUserId: 400, savedPeerUserId: 400, date: self.baseDate, replyToMessageId: 6)
        ], users: [StateSyncApi.user(id: 400, firstName: "Sender")])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 20, [
            MonoforumFillApi.message(id: 6, channelId: 320, fromUserId: 500, savedPeerUserId: 400, date: self.baseDate - 100)
        ], users: [StateSyncApi.user(id: 500, firstName: "Author")])))
        self.server.on(getSavedDialogsByID, .result(MonoforumFillApi.noSavedDialogs()))

        let result = self.fixture.wait(fetchMessageHistoryHole(
            accountPeerId: StateSyncFixture.accountPeerId,
            source: .network(self.network),
            postbox: self.fixture.postbox,
            peerInput: .direct(peerId: monoforumId, threadId: nil),
            namespace: Namespaces.Message.Cloud,
            direction: .range(start: self.messageId(monoforumId, Int32.max - 1), end: self.messageId(monoforumId, 1)),
            space: .everywhere,
            count: 100
        )) ?? nil

        XCTAssertEqual(self.server.requestNames, [getHistory, Name.channelsGetMessages, getSavedDialogsByID])
        XCTAssertEqual(self.server.requests.dropFirst(1).first?.payload, Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: 320, accessHash: 1)), id: [.inputMessageReplyTo(.init(id: 11))]).1.makeData())
        // flags.1: `parent_peer` present.
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, Api.functions.messages.getSavedDialogsByID(flags: 1 << 1, parentPeer: .inputPeerChannel(.init(channelId: 320, accessHash: 1)), ids: [.inputPeerUser(.init(userId: 400, accessHash: 1))]).1.makeData(), "arguments: \(self.server.requests.dropFirst(2).first?.arguments ?? "none")")
        XCTAssertEqual(result?.ids, [self.messageId(monoforumId, 11)])
        XCTAssertEqual(self.fixture.message(self.messageId(monoforumId, 11))?.threadId, threadUserId.toInt64())
        XCTAssertNotNil(self.fixture.peer(threadUserId))
        // C3: the target and its author, fetched before the page was stored, are stored with it.
        XCTAssertNotNil(self.fixture.message(self.messageId(monoforumId, 6)))
        XCTAssertNotNil(self.fixture.peer(targetAuthorId))
    }
}
```

Run:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: GREEN at HEAD. If `getSavedDialogsByID` is missing from the log and the fill never completes, the thread
peer was not found (`additionalPeers` must carry user 400 from the page); check the page's `users`.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 490 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+1 test (`MonoforumHistoryFillTests`).

## Risks

- The `getSavedDialogsByID` payload depends on `apiInputPeer` of the page's user (access hash 1, `StateSyncApi.user`).

## Commit message

```
TelegramCore tests: cover the monoforum history fill

A monoforum shares the forum arm of fetchMessageHistoryHole: the page's reply
target is fetched and its saved-peer thread resolved with getSavedDialogsByID
before the page is stored, with the target and its author.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
