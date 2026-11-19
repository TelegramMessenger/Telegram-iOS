import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

/// A message search result names the topic its message is in, on the author line, from the message's thread info. A
/// Saved Messages sub-chat has thread info too (an empty title and colour 0, `ForumChannels.swift`), but it is not a
/// topic: the row drew a blank blue topic icon there, under the first letters of the preview (issue #203).
final class ChatListSearchResultTopicTests: XCTestCase {
    private let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
    private let otherUserId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(100))

    private func user(_ id: PeerId, botInfo: BotUserInfo? = nil) -> TelegramUser {
        return TelegramUser(id: id, accessHash: nil, firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: botInfo, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func channel(flags: TelegramChannelFlags) -> TelegramChannel {
        return TelegramChannel(id: self.channelId, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func row(_ peer: Peer) -> EngineRenderedPeer {
        return EngineRenderedPeer(peerId: peer.id, peers: [peer.id: EnginePeer(peer)], associatedMedia: [:])
    }

    private func message(in peerId: PeerId, threadId: Int64?, threadInfo: EngineMessage.AssociatedThreadInfo?, peers: [Peer] = []) -> EngineMessage {
        var messagePeers: [PeerId: EnginePeer] = [:]
        for peer in peers {
            messagePeers[peer.id] = EnginePeer(peer)
        }
        return EngineMessage(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "благодарю", attributes: [], media: [], peers: messagePeers, associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: threadInfo, associatedStories: [:])
    }

    func testAForumMessageNamesItsTopic() {
        let info = EngineMessage.AssociatedThreadInfo(title: "Releases", icon: nil, iconColor: 0x6FB9F0, isClosed: false)
        let topic = chatListSearchResultTopic(chatPeer: self.row(self.channel(flags: .isForum)), message: self.message(in: self.channelId, threadId: 5, threadInfo: info), accountPeerId: self.accountPeerId)
        XCTAssertEqual(topic?.id, 5)
        XCTAssertEqual(topic?.title, "Releases")
        XCTAssertEqual(topic?.iconColor, 0x6FB9F0)
        XCTAssertNil(topic?.threadPeer)
    }

    func testAMonoforumMessageNamesItsSubChatsPeer() {
        let info = EngineMessage.AssociatedThreadInfo(title: "", icon: nil, iconColor: 0, isClosed: false)
        let message = self.message(in: self.channelId, threadId: self.otherUserId.toInt64(), threadInfo: info, peers: [self.user(self.otherUserId)])
        let topic = chatListSearchResultTopic(chatPeer: self.row(self.channel(flags: .isMonoforum)), message: message, accountPeerId: self.accountPeerId)
        XCTAssertEqual(topic?.id, self.otherUserId.toInt64())
        XCTAssertEqual(topic?.threadPeer?.id, self.otherUserId)
    }

    func testABotForumMessageNamesItsTopic() {
        let bot = self.user(self.otherUserId, botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil))
        let info = EngineMessage.AssociatedThreadInfo(title: "Ideas", icon: nil, iconColor: 0x6FB9F0, isClosed: false)
        let topic = chatListSearchResultTopic(chatPeer: self.row(bot), message: self.message(in: self.otherUserId, threadId: 3, threadInfo: info), accountPeerId: self.accountPeerId)
        XCTAssertEqual(topic?.id, 3)
        XCTAssertEqual(topic?.title, "Ideas")
    }

    func testASavedMessagesSubChatIsNoTopic() {
        let info = EngineMessage.AssociatedThreadInfo(title: "", icon: nil, iconColor: 0, isClosed: false)
        let message = self.message(in: self.accountPeerId, threadId: self.otherUserId.toInt64(), threadInfo: info, peers: [self.user(self.otherUserId)])
        XCTAssertNil(chatListSearchResultTopic(chatPeer: self.row(self.user(self.accountPeerId)), message: message, accountPeerId: self.accountPeerId))
    }

    func testAMessageWithoutThreadInfoNamesNoTopic() {
        XCTAssertNil(chatListSearchResultTopic(chatPeer: self.row(self.channel(flags: .isForum)), message: self.message(in: self.channelId, threadId: 5, threadInfo: nil), accountPeerId: self.accountPeerId))
    }
}
