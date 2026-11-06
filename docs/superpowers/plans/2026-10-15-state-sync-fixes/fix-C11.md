# Fix C11 (channels group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `C11`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

resolveForumThreads(fetchedChatList:) (Sync/SyncResolve.swift:410-574) collects the thread ids to resolve at :413-421. It looks each message's peer up with `fetchedChatList.peers.peers.first(where: { $0.key == message.id.peerId })?.value`, for both the forum-channel check (:415) and the bot-forum check (:417).

FetchedChatList.peers is built from AccumulatedPeers(chats:users:) unions (FetchChatList.swift:73, 328-378). Those keep groups and channels in `.peers` and all users, bots included, as Api.User in `.users`, so the `as? TelegramUser` branch can never match.

Result: a bot with topics (BotUserInfoFlags.hasForum) gets no messages.getForumTopicsByID and no threadInfos from fetchChatList (chat-list holes, _internal_resetAccountState). Its top message does carry a thread id, because parseDialogs builds StoreMessage with `peers.get(peerId)?.isForumOrMonoForum` (FetchChatList.swift:174).

Introduced in 1d06c3f058. The state: variant (:55-240) is not affected, because state.peers holds merged users. No test pins it.

## Design

Look the peer up once with `let peer = fetchedChatList.peers.get(message.id.peerId)` and use it for both checks.

AccumulatedPeers.get returns `.peers[id]` first, which is identical to today for channels, and otherwise builds TelegramUser(user:) from `.users`. parseDialogs and this function's own request loop (:440 `fetchedChatList.peers.get(peerId)`) already use it. It also removes the per-message linear scan.

Hoisting into one `let` builds the TelegramUser once per bot-forum message instead of twice. The strictly two-line alternative, replacing each `.peers.first(where:)?.value` with `.get(...)` in place, is equivalent and acceptable if the owner prefers the smaller diff.

Rejected: extracting a pure `forumThreadIds(in:)` helper for a Postbox-free unit test. That is a production refactor, and a Postbox-free test cannot see this bug anyway: the buggy and fixed code differ only in whether a request is sent.

## Behaviour change

fetchChatList (chat-list hole fills in every folder, and the account reset) now sends messages.getForumTopicsByID(peer: inputPeerUser(bot), topics: [...]) for each bot with topics whose top message on the page is in a topic with no stored thread info. It runs in parallel (combineLatest) with the forum groups' requests the page already sends, so such a page now also waits for that round trip.

The returned topic infos land in FetchedChatList.threadInfos, and fetchChatListHole and _internal_resetAccountState store them with the page (setMessageHistoryThreadInfo plus tag summaries). Bot topic titles and headers then appear without opening the bot.

A failed request maps to nil, as for forums, with no retry. Forum supergroups and all non-bot users are unaffected: their lookup result is identical.

## RED (before the production change)

Expected failures on HEAD: testBotForumTopicIsResolved fails three assertions:
- requestNames is empty instead of [messages.getForumTopicsByID]
- the first payload is nil instead of the getForumTopicsByID(inputPeerUser(600, accessHash 1), topics [7]) bytes
- threadInfos[(bot 600, thread 7)]?.data.info.title is nil instead of Topic.
The precondition message.threadId == 7 passes.

The controls testForumGroupTopicIsResolved and testBotWithoutTopicsIsNotResolved pass on HEAD and after the fix.

This is a prediction from the code path, not a test run. On HEAD no request is sent at all, so nothing can hang.

## Risks

- Chat-list fills (and the account reset) that include bot forums gain one getForumTopicsByID round trip per such bot, and wait for it. This already happens for forum groups, and for bot forums on the update path (resolveForumThreads(state:)).
- testBotWithoutTopicsIsNotResolved builds its message with peerIsForum: true although the bot lacks hasForum; in production such a message would get no thread id. This is deliberately contrived, to reach and pin the hasForum gate.
- The bot is built with bot_info_version set, because flags.14 also carries it (the StateSyncApi flags rule). These values are never serialized here.

## New test files created by `apply_fix.py --tests`

### `submodules/TelegramCore/Tests/StateSync/ChatListForumThreadsTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getForumTopicsByID = "messages.getForumTopicsByID"

/// Api values only these tests need.
private enum ChatListForumApi {
    /// `user#b1b8cc83` for a bot: `bot` flags.14 (which also carries `bot_info_version`, so that is set
    /// too), `access_hash` flags.0, `first_name` flags.1, and `bot_forum_view` flags2.16 when the bot's
    /// chat has topics (`BotUserInfoFlags.hasForum`).
    static func bot(id: Int64, hasForum: Bool) -> Api.User {
        let flags: Int32 = (1 << 0) | (1 << 1) | (1 << 14)
        let flags2: Int32 = hasForum ? (1 << 16) : 0
        return .user(.init(flags: flags, flags2: flags2, id: id, accessHash: 1, firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: nil, status: nil, botInfoVersion: 1, restrictionReason: nil, botInlinePlaceholder: nil, langCode: nil, emojiStatus: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, botActiveUsers: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedCommunityId: nil))
    }

    /// `channel#d49f34c6` for a forum supergroup: `megagroup` flags.8, `access_hash` flags.13,
    /// `forum` flags.30.
    static func forumGroup(id: Int64) -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13) | (1 << 30)
        return .channel(.init(flags: flags, flags2: 0, id: id, accessHash: 1, title: "Forum", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil))
    }

    /// A message from bot `botId` in its chat, in topic `topicId`: `from_id` flags.8, `reply_to` flags.3
    /// with a header that has `forum_topic` flags.3 and `reply_to_msg_id` flags.4, which is how a bot
    /// forum's message gets its thread id (StoreMessage_Telegram.swift).
    static func botTopicMessage(id: Int32, botId: Int64, topicId: Int32, date: Int32) -> Api.Message {
        let replyHeader: Api.MessageReplyHeader = .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topicId, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil))
        return .message(.init(flags: (1 << 3) | (1 << 8), flags2: 0, id: id, fromId: StateSyncApi.peerUser(botId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerUser(botId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: replyHeader, date: date, message: "text", media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// `forumTopic#fcdad815` with no optional field set (`icon_emoji_id` flags.0, `draft` flags.4 clear).
    static func forumTopic(id: Int32, peer: Api.Peer, title: String, topMessage: Int32) -> Api.ForumTopic {
        return .forumTopic(.init(flags: 0, id: id, date: 1, peer: peer, title: title, iconColor: 0, iconEmojiId: nil, topMessage: topMessage, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVotesCount: 0, fromId: peer, notifySettings: StateSyncApi.emptyNotifySettings(), draft: nil))
    }

    /// Answer to `messages.getForumTopicsByID`.
    static func forumTopics(_ topics: [Api.ForumTopic], pts: Int32) -> Api.messages.ForumTopics {
        return .forumTopics(.init(flags: 0, count: Int32(topics.count), topics: topics, messages: [], chats: [], users: [], pts: pts))
    }
}

/// `resolveForumThreads(fetchedChatList:)`, the last step of `fetchChatList` (login, chat-list holes,
/// account reset): the topic infos of the forum messages a chat-list page carries are requested and
/// returned in `threadInfos`. The page's peers are what `parseDialogs` builds,
/// `AccumulatedPeers(chats:users:)`: groups and channels in `peers`, users (bots too) in `users`.
final class ChatListForumThreadsTests: StateSyncTestCase {
    private func chatList(peers: AccumulatedPeers, messages: [StoreMessage]) -> FetchedChatList {
        return FetchedChatList(
            chatPeerIds: messages.compactMap { message -> PeerId? in
                if case let .Id(id) = message.id {
                    return id.peerId
                } else {
                    return nil
                }
            },
            peers: peers,
            notificationSettings: [:],
            ttlPeriods: [:],
            viewForumAsMessages: [:],
            readStates: [:],
            mentionTagSummaries: [:],
            reactionTagSummaries: [:],
            pollVoteTagSummaries: [:],
            channelStates: [:],
            storeMessages: messages,
            topMessageIds: [:],
            lowerNonPinnedIndex: nil,
            pinnedItemIds: nil,
            folderSummaries: [:],
            peerGroupIds: [:],
            threadInfos: [:],
            inputStates: []
        )
    }

    private func resolve(_ chatList: FetchedChatList, file: StaticString = #filePath, line: UInt = #line) -> FetchedChatList? {
        return self.fixture.wait(resolveForumThreads(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, source: .network(self.network), fetchedChatList: chatList), file: file, line: line)
    }

    /// C11. A bot with topics: its chat's top message carries a thread id, and the bot is in the page's
    /// `users`. Its topic info is requested and returned.
    func testBotForumTopicIsResolved() {
        let botId = StateSyncFixture.userPeerId(600)
        let peers = AccumulatedPeers(chats: [], users: [ChatListForumApi.bot(id: 600, hasForum: true)])
        // The way parseDialogs builds the message: a forum peer's message gets its topic as thread id.
        guard let message = StoreMessage(apiMessage: ChatListForumApi.botTopicMessage(id: 20, botId: 600, topicId: 7, date: self.baseDate), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: peers.get(botId)?.isForumOrMonoForum ?? false) else {
            XCTFail("the message does not parse")
            return
        }
        XCTAssertEqual(message.threadId, 7)
        self.server.on(getForumTopicsByID, .result(ChatListForumApi.forumTopics([
            ChatListForumApi.forumTopic(id: 7, peer: StateSyncApi.peerUser(600), title: "Topic", topMessage: 20)
        ], pts: 1)))

        let resolved = self.resolve(self.chatList(peers: peers, messages: [message]))

        // C11: requested once, for the bot's topic.
        XCTAssertEqual(self.server.requestNames, [getForumTopicsByID])
        XCTAssertEqual(self.server.requests.first?.payload, Api.functions.messages.getForumTopicsByID(peer: .inputPeerUser(.init(userId: 600, accessHash: 1)), topics: [7]).1.makeData())
        XCTAssertEqual(resolved?.threadInfos[PeerAndBoundThreadId(peerId: botId, threadId: 7)]?.data.info.title, "Topic")
    }

    /// Control for C11: a forum supergroup is in the page's `peers`, and its topic was resolved before the
    /// fix as after it.
    func testForumGroupTopicIsResolved() {
        let forumId = StateSyncFixture.channelPeerId(700)
        let peers = AccumulatedPeers(chats: [ChatListForumApi.forumGroup(id: 700)], users: [])
        guard let message = StoreMessage(apiMessage: StateSyncApi.channelPost(id: 30, channelId: 700, date: self.baseDate), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: peers.get(forumId)?.isForumOrMonoForum ?? false) else {
            XCTFail("the message does not parse")
            return
        }
        XCTAssertEqual(message.threadId, 1)
        self.server.on(getForumTopicsByID, .result(ChatListForumApi.forumTopics([
            ChatListForumApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(700), title: "General", topMessage: 30)
        ], pts: 1)))

        let resolved = self.resolve(self.chatList(peers: peers, messages: [message]))

        XCTAssertEqual(self.server.requestNames, [getForumTopicsByID])
        XCTAssertEqual(self.server.requests.first?.payload, Api.functions.messages.getForumTopicsByID(peer: .inputPeerChannel(.init(channelId: 700, accessHash: 1)), topics: [1]).1.makeData())
        XCTAssertEqual(resolved?.threadInfos[PeerAndBoundThreadId(peerId: forumId, threadId: 1)]?.data.info.title, "General")
    }

    /// Control for C11: a bot without topics asks for nothing, even for a message that carries a thread
    /// id (built here as a forum peer's message would be; the bot's own flags say it has no topics).
    func testBotWithoutTopicsIsNotResolved() {
        let peers = AccumulatedPeers(chats: [], users: [ChatListForumApi.bot(id: 601, hasForum: false)])
        guard let message = StoreMessage(apiMessage: ChatListForumApi.botTopicMessage(id: 20, botId: 601, topicId: 7, date: self.baseDate), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: true) else {
            XCTFail("the message does not parse")
            return
        }
        XCTAssertEqual(message.threadId, 7)

        let resolved = self.resolve(self.chatList(peers: peers, messages: [message]))

        XCTAssertEqual(self.server.requestNames, [])
        XCTAssertEqual(resolved?.threadInfos.isEmpty, true)
    }
}
```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/SyncResolve.swift`

Replace:

```swift
        if let threadId = message.threadId {
            if let channel = fetchedChatList.peers.peers.first(where: { $0.key == message.id.peerId })?.value as? TelegramChannel, case .group = channel.info, (channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum)) {
                forumThreadIds.insert(PeerAndBoundThreadId(peerId: message.id.peerId, threadId: threadId))
            } else if let user = fetchedChatList.peers.peers.first(where: { $0.key == message.id.peerId })?.value as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
```

with:

```swift
        if let threadId = message.threadId {
            // `get` also covers `users`, where the chat list's users (bots with topics among them) are.
            let peer = fetchedChatList.peers.get(message.id.peerId)
            if let channel = peer as? TelegramChannel, case .group = channel.info, (channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum)) {
                forumThreadIds.insert(PeerAndBoundThreadId(peerId: message.id.peerId, threadId: threadId))
            } else if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
```

## Commit message

```
TelegramCore: resolve bot-forum topics in chat-list fetches (C11)

resolveForumThreads(fetchedChatList:) looked each message's peer up in `peers.peers`, which
holds groups and channels only; a chat list's users, bots with topics among them, are in
`users`, so the bot-forum branch never matched and those bots' topic infos were never
requested (1d06c3f058). It now uses AccumulatedPeers.get, as parseDialogs and the request loop
below already do.

Tests: ChatListForumThreadsTests calls resolveForumThreads(fetchedChatList:) with a scripted
messages.getForumTopicsByID: a bot with topics (fails before), and as controls a forum
supergroup and a bot without topics.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
