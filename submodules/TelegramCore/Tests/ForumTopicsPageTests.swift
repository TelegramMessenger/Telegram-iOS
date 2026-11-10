import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class ForumTopicsPageTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(123))
    private let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    func testFilterPresenceAndExplicitFalse() {
        let offset = ForumTopicsPage.Offset(date: 40, messageId: 32, topicId: 12)
        let icon: Int64 = 0x1234_5678_9abc_def0
        let request = forumTopicsPageRequest(peer: .inputPeerSelf, query: "tag", iconEmojiId: icon, isClosed: false, offset: offset, limit: 20)
        let bytes = BufferReader(request.1)

        XCTAssertEqual(request.0.name, "messages.getForumTopics")
        XCTAssertEqual(bytes.readInt32(), Int32(bitPattern: 0xc68c219a))
        XCTAssertEqual(bytes.readInt32(), 7)
        XCTAssertEqual(bytes.readInt32(), Int32(bitPattern: 0x7da07ec9))
        XCTAssertEqual(bytes.readInt32(), 0x67617403)
        XCTAssertEqual(bytes.readInt64(), icon)
        XCTAssertEqual(bytes.readInt32(), Int32(bitPattern: 0xbc799737))
        XCTAssertEqual(bytes.readInt32(), offset.date)
        XCTAssertEqual(bytes.readInt32(), offset.messageId)
        XCTAssertEqual(bytes.readInt32(), offset.topicId)
        XCTAssertEqual(bytes.readInt32(), 20)

        for (state, flags, boolConstructor) in [(Optional<Bool>.none, Int32(0), nil), (true, 4, Int32(bitPattern: 0x997275b5))] {
            let page = forumTopicsPageRequest(peer: .inputPeerSelf, query: nil, iconEmojiId: nil, isClosed: state, offset: nil, limit: 100)
            let wire = BufferReader(page.1)
            XCTAssertEqual(wire.readInt32(), Int32(bitPattern: 0xc68c219a))
            XCTAssertEqual(wire.readInt32(), flags)
            XCTAssertEqual(wire.readInt32(), Int32(bitPattern: 0x7da07ec9))
            if let boolConstructor {
                XCTAssertEqual(wire.readInt32(), boolConstructor)
            }
            XCTAssertEqual(wire.readInt32(), 0)
            XCTAssertEqual(wire.readInt32(), 0)
            XCTAssertEqual(wire.readInt32(), 0)
            XCTAssertEqual(wire.readInt32(), 100)
        }
    }

    func testResponseMetadataAndPagination() throws {
        let apiPeer = Api.Peer.peerChannel(.init(channelId: 123))
        let topic = Api.ForumTopic.forumTopic(.init(
            flags: 5, id: 15, date: 88, peer: apiPeer, title: "Closed", iconColor: 4, iconEmojiId: 999,
            topMessage: 30, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 0, unreadMentionsCount: 0,
            unreadReactionsCount: 0, unreadPollVotesCount: 0, fromId: apiPeer, notifySettings: .peerNotifySettings(.init(
                flags: 0, showPreviews: nil, silent: nil, muteUntil: nil, iosSound: nil, androidSound: nil, otherSound: nil,
                storiesMuted: nil, storiesHideSender: nil, storiesIosSound: nil, storiesAndroidSound: nil, storiesOtherSound: nil
            )), draft: nil
        ))
        let response = Api.messages.ForumTopics.forumTopics(.init(
            flags: 1, topIcons: nil, count: 42, topics: [topic], messages: [], chats: [], users: [], pts: 5
        ))
        let bytes = Buffer()
        Api.serializeObject(response, buffer: bytes, boxed: true)
        let reader = BufferReader(bytes)
        XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0xa9ce6e95))
        XCTAssertEqual(reader.readInt32(), 1)
        XCTAssertEqual(reader.readInt32(), 42)

        let request = forumTopicsPageRequest(peer: .inputPeerSelf, query: "Closed", iconEmojiId: nil, isClosed: nil, offset: nil, limit: 20)
        let parsed = try XCTUnwrap(request.2.parse(bytes))
        let result = forumTopicsPage(result: parsed, accountPeerId: self.accountPeerId, peerId: self.peerId, offset: nil)
        XCTAssertEqual(result.totalCount, 42)
        XCTAssertNil(result.topIconEmojiIds)
        XCTAssertTrue(result.orderByCreationDate)
        let item = try XCTUnwrap(result.topics.first)
        XCTAssertEqual(item.id, 15)
        XCTAssertEqual(item.info.icon, 999)
        XCTAssertTrue(item.isClosed)
        let offset = ForumTopicsPage.Offset(date: 88, messageId: 30, topicId: 15)
        XCTAssertEqual(result.nextOffset, offset)
        XCTAssertNil(forumTopicsPage(result: parsed, accountPeerId: self.accountPeerId, peerId: self.peerId, offset: offset).nextOffset)
    }

    func testTopIconsAndLegacyResponseCompatibility() throws {
        let legacyRequest = Api.functions.messages.getForumTopicsLegacy(flags: 0, peer: .inputPeerSelf, q: nil, offsetDate: 0, offsetId: 0, offsetTopic: 0, limit: 20)
        XCTAssertEqual(BufferReader(legacyRequest.1).readInt32(), Int32(bitPattern: 0x3ba47bff))
        let legacy = Api.messages.ForumTopics.forumTopicsLegacy(.init(flags: 0, count: 2, topics: [], messages: [], chats: [], users: [], pts: 1))
        let legacyBytes = Buffer()
        Api.serializeObject(legacy, buffer: legacyBytes, boxed: true)
        XCTAssertEqual(BufferReader(legacyBytes).readInt32(), Int32(bitPattern: 0x367617d3))
        let legacyResult = try XCTUnwrap(legacyRequest.2.parse(legacyBytes))
        XCTAssertNil(legacyResult.payload.topIcons)

        let newRequest = forumTopicsPageRequest(peer: .inputPeerSelf, query: nil, iconEmojiId: nil, isClosed: nil, offset: nil, limit: 20)
        let iconLists: [[Int64]] = [[], [999, 777]]
        for icons in iconLists {
            let response = Api.messages.ForumTopics.forumTopics(.init(flags: 2, topIcons: icons, count: 2, topics: [], messages: [], chats: [], users: [], pts: 1))
            let bytes = Buffer()
            Api.serializeObject(response, buffer: bytes, boxed: true)
            let reader = BufferReader(bytes)
            XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0xa9ce6e95))
            XCTAssertEqual(reader.readInt32(), 2)
            XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0x1cb5c415))
            XCTAssertEqual(reader.readInt32(), Int32(icons.count))
            for icon in icons {
                XCTAssertEqual(reader.readInt64(), icon)
            }
            XCTAssertEqual(reader.readInt32(), 2)

            let parsed = try XCTUnwrap(newRequest.2.parse(bytes))
            XCTAssertEqual(parsed.payload.topIcons, icons)
            XCTAssertNotNil(legacyRequest.2.parse(bytes))
            let result = forumTopicsPage(result: parsed, accountPeerId: self.accountPeerId, peerId: self.peerId, offset: nil)
            XCTAssertEqual(result.totalCount, 2)
            XCTAssertEqual(result.topIconEmojiIds, icons)
            XCTAssertNil(result.nextOffset)
        }
    }
}
