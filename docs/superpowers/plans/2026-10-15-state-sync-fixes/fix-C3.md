# Fix C3 (channels group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `C3`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

The bug is in withResolvedAssociatedMessages (Holes.swift:194-368). Its branch that fetched reply and general targets (:245-316):
- parses them into `additionalMessages` (:323-330)
- merges their chats and users into `additionalPeers` (:332, then `let additionalPeers = parsedPeers.union(with: additionalPeers)` at :338).

Its thread arm, `if resolveThreads && !threadIds.isEmpty` (:348-354), then calls `f(transaction, parsedPeers, [])` at :352 and discards both. Only the non-thread arm (:355-358) passes `f(transaction, additionalPeers, additionalMessages)`.

fetchMessageHistoryHole takes the thread arm for every forum and monoforum fill (`if peer.isForumOrMonoForum` at :1248, resolveThreads: true at :1250). Every channel message has a threadId (General = 1). So storeReferencedData (:1215-1245) receives [] and stores neither the targets nor their authors, and does not re-add the messages that reference them. This comes after a channels.getMessages round trip that blocks the fill.

Introduced in 09c49d47d9. No test pins it.

## Design

In the thread arm, call `f(transaction, additionalPeers, additionalMessages)`. These are the merged peers and fetched messages already in scope, exactly what the non-thread arm passes (the verdict's FIX).

The oldText includes the `resolveForumThreads(... additionalPeers: additionalPeers, ...)` line because `return f(transaction, parsedPeers, [])` occurs three times in the function (:234, :239, :352). The two early-branch occurrences are correct, since nothing was fetched there, and stay.

Rejected: extracting a pure `referencedDataToStore(...)` decision to unit-test without the network (the verdict's TEST idea). It is a refactor, and the harness can drive the real entry point deterministically.

## Behaviour change

Forum and monoforum history fills (fetchMessageHistoryHole with resolveThreads: true) now store, in the same transaction that stores the page and closes the hole:
- the reply and general targets they fetched (AddMessages .Random)
- the chats and users that came with them, merged with the page's own peers.

storeReferencedData then re-adds the page messages that reference those targets. This is an InsertExistingMessage update in the same transaction, version-checked as in the non-forum path.

Unchanged:
- the requests and their order: getHistory/getReplies/getSavedHistory, then channels.getMessages or messages.getMessages, then messages.getForumTopicsByID/getSavedDialogsByID
- the fill's result (removed indices, ids).

Targets already in Postbox are still filtered out before fetching (filterStoredMessageIds at :221), so nothing already stored is rewritten.

## RED (before the production change)

Expected failures on HEAD: testForumFillStoresFetchedReplyTargetAndItsPeers fails its two final assertions, both XCTAssertNotNil:
- on self.fixture.message(self.messageId(forumId, 6))
- on self.fixture.peer(targetAuthorId), because user 500 arrives only in the channels.getMessages answer.

These pass on HEAD and after the fix: the request log [messages.getHistory, channels.getMessages, messages.getForumTopicsByID], both payloads, result.ids == [11], message 11 and user 400.

This is a prediction from the code path, not a test run. Every request is answered, so RED cannot hang.

## Risks

- The forum fill's single store transaction now does slightly more work: targets, peers, and re-adding the referencing page messages. The re-add in the same transaction is redundant for rendering, because the target is present when the page first renders. But storeReferencedData has done it by design since c383e0d92d, in a path shared by both branches; skipping it in the forum branch would be a change beyond the fix.
- Cross-chat targets (reply_to_peer_id elsewhere) and their peers are now stored by forum fills too, as non-forum fills already do.
- Combined with C2, every forum path keeps its reply targets. Nothing else in the group depends on C3.

## New test files created by `apply_fix.py --tests`

### `submodules/TelegramCore/Tests/StateSync/ForumHistoryFillTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getForumTopicsByID = "messages.getForumTopicsByID"

/// Api values only these tests need.
private enum ForumFillApi {
    /// `message#7600b9d3` in supergroup `channelId` from user `fromUserId`: `from_id` flags.8,
    /// `reply_to` flags.3. A reply header without `forum_topic` puts it in the forum's General topic,
    /// as a message with no reply does (`threadId = 1`, StoreMessage_Telegram.swift).
    static func groupMessage(id: Int32, channelId: Int64, fromUserId: Int64, date: Int32, replyToMessageId: Int32? = nil) -> Api.Message {
        var flags: Int32 = 1 << 8
        if replyToMessageId != nil {
            flags |= 1 << 3
        }
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(fromUserId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: replyToMessageId.flatMap { StateSyncApi.replyHeader(toMessageId: $0) }, date: date, message: "text", media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }
}

/// History fills of a forum. `fetchMessageHistoryHole` for a peer whose `isForumOrMonoForum` is true
/// resolves what the page references (reply targets, topic infos) BEFORE it stores the page
/// (`withResolvedAssociatedMessages(resolveThreads: true)`, Holes.swift); other peers store first.
/// No state manager is involved: the fill only needs an authorized account state and the network.
final class ForumHistoryFillTests: StateSyncTestCase {
    /// C3. A forum page holding a reply to a message outside the page fetches the target
    /// (channels.getMessages) and then the page's topic info (messages.getForumTopicsByID), and stores
    /// the target and the users that came with it in the transaction that stores the page.
    func testForumFillStoresFetchedReplyTargetAndItsPeers() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forumId = StateSyncFixture.channelPeerId(310)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: forumId, accessHash: 1, title: "F310", isBroadcast: false).withUpdatedFlags([.isForum]), state: nil)
        let replyAuthorId = StateSyncFixture.userPeerId(400)
        let targetAuthorId = StateSyncFixture.userPeerId(500)

        // `chats: []` in every answer: a chat there would be merged over the stored forum
        // (AccumulatedPeers(transaction:chats:users:)) and stored by the fill.
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 20, [
            ForumFillApi.groupMessage(id: 11, channelId: 310, fromUserId: 400, date: self.baseDate, replyToMessageId: 6)
        ], users: [StateSyncApi.user(id: 400, firstName: "Replier")])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 20, [
            ForumFillApi.groupMessage(id: 6, channelId: 310, fromUserId: 500, date: self.baseDate - 100)
        ], users: [StateSyncApi.user(id: 500, firstName: "Author")])))
        self.server.on(getForumTopicsByID, .result(StateSyncApi.forumTopics(pts: 20)))

        let result = self.fixture.wait(fetchMessageHistoryHole(
            accountPeerId: StateSyncFixture.accountPeerId,
            source: .network(self.network),
            postbox: self.fixture.postbox,
            peerInput: .direct(peerId: forumId, threadId: nil),
            namespace: Namespaces.Message.Cloud,
            direction: .range(start: self.messageId(forumId, Int32.max - 1), end: self.messageId(forumId, 1)),
            space: .everywhere,
            count: 100
        )) ?? nil

        XCTAssertEqual(self.server.requestNames, [getHistory, Name.channelsGetMessages, getForumTopicsByID])
        XCTAssertEqual(self.server.requests.dropFirst(1).first?.payload, Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: 310, accessHash: 1)), id: [.inputMessageReplyTo(.init(id: 11))]).1.makeData())
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, Api.functions.messages.getForumTopicsByID(peer: .inputPeerChannel(.init(channelId: 310, accessHash: 1)), topics: [1]).1.makeData())
        XCTAssertEqual(result?.ids, [self.messageId(forumId, 11)])
        XCTAssertNotNil(self.fixture.message(self.messageId(forumId, 11)))
        XCTAssertNotNil(self.fixture.peer(replyAuthorId))
        // C3: the target and its author, fetched before the page was stored, are stored with it.
        XCTAssertNotNil(self.fixture.message(self.messageId(forumId, 6)))
        XCTAssertNotNil(self.fixture.peer(targetAuthorId))
    }
}
```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Holes.swift`

Replace:

```swift
                                return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: source, additionalPeers: additionalPeers, ids: Array(threadIds))
                                |> mapToSignal { _ -> Signal<T, NoError> in
                                    return postbox.transaction { transaction -> T in
                                        return f(transaction, parsedPeers, [])
                                    }
                                }
```

with:

```swift
                                return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: source, additionalPeers: additionalPeers, ids: Array(threadIds))
                                |> mapToSignal { _ -> Signal<T, NoError> in
                                    return postbox.transaction { transaction -> T in
                                        return f(transaction, additionalPeers, additionalMessages)
                                    }
                                }
```

## Commit message

```
TelegramCore: store the reply targets a forum history fill fetches (C3)

withResolvedAssociatedMessages' thread arm (forum and monoforum fills, resolveThreads: true)
fetched the page's reply and referenced targets, then called its continuation with the page's
own peers and no messages, so the targets, their chats and users were thrown away and the
replies kept an empty header (09c49d47d9). It now passes the merged peers and the fetched
messages, as the non-thread arm does.

Test: ForumHistoryFillTests drives fetchMessageHistoryHole for a forum through the scripted
server (getHistory, channels.getMessages, messages.getForumTopicsByID).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
