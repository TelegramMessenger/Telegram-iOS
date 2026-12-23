import XCTest
import Postbox
@testable import TelegramCore

/// A user who moves to a new phone while sharing an indefinite live location leaves the old phone's message
/// active forever, so a chat can hold several active live locations from one person. Viewers show only the
/// newest of them: the one whose position was updated (the message edited) last.
final class NewestLiveLocationPerAuthorTests: XCTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(1))

    private func user(_ id: Int64) -> TelegramUser {
        return TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
            accessHash: nil, firstName: "User \(id)", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
    }

    private func liveLocation(_ id: Int32, author: Peer?, timestamp: Int32, editDate: Int32? = nil) -> EngineMessage {
        var attributes: [MessageAttribute] = []
        if let editDate {
            attributes.append(EditedMessageAttribute(date: editDate, isHidden: false))
        }
        let map = TelegramMediaMap(latitude: 55.75, longitude: 37.62, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: liveLocationIndefinitePeriod)
        return EngineMessage(Message(
            stableId: UInt32(id),
            stableVersion: 0,
            id: MessageId(peerId: self.chatId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: timestamp,
            flags: [.Incoming],
            tags: [.liveLocation],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: "",
            attributes: attributes,
            media: [map],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        ))
    }

    private func ids(_ messages: [EngineMessage]) -> [Int32] {
        return messages.map { $0.id.id }
    }

    func testUpdateTimestampIsTheEditDateFallingBackToTheSendDate() {
        let alice = self.user(1)
        XCTAssertEqual(liveLocationUpdateTimestamp(self.liveLocation(1, author: alice, timestamp: 100, editDate: 900)), 900)
        XCTAssertEqual(liveLocationUpdateTimestamp(self.liveLocation(2, author: alice, timestamp: 100)), 100)
    }

    func testSameAuthorTwiceKeepsTheMostRecentlyUpdated() {
        let alice = self.user(1)
        // The old phone's message was sent first and stopped updating; the new phone's one is updated now.
        let oldPhone = self.liveLocation(10, author: alice, timestamp: 100, editDate: 200)
        let newPhone = self.liveLocation(20, author: alice, timestamp: 300, editDate: 900)
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor([oldPhone, newPhone])), [20])
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor([newPhone, oldPhone])), [20])
    }

    func testUpdateTimeWinsOverSendTime() {
        let alice = self.user(1)
        // The later-sent message is the one that went stale.
        let stillUpdating = self.liveLocation(10, author: alice, timestamp: 100, editDate: 900)
        let stale = self.liveLocation(20, author: alice, timestamp: 300)
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor([stillUpdating, stale])), [10])
    }

    func testDifferentAuthorsAreAllKeptInOrder() {
        let alice = self.user(1)
        let bob = self.user(2)
        let messages = [
            self.liveLocation(30, author: bob, timestamp: 100),
            self.liveLocation(10, author: alice, timestamp: 500),
        ]
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor(messages)), [30, 10])
    }

    func testEqualUpdateTimesKeepTheLaterMessageWhateverTheOrder() {
        let alice = self.user(1)
        let first = self.liveLocation(10, author: alice, timestamp: 100, editDate: 500)
        let second = self.liveLocation(20, author: alice, timestamp: 100, editDate: 500)
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor([first, second])), [20])
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor([second, first])), [20])
    }

    func testMixedAuthorsKeepTheSurvivorsInPlace() {
        let alice = self.user(1)
        let bob = self.user(2)
        let messages = [
            self.liveLocation(10, author: alice, timestamp: 100, editDate: 200),
            self.liveLocation(15, author: bob, timestamp: 150),
            self.liveLocation(20, author: alice, timestamp: 300, editDate: 900),
        ]
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor(messages)), [15, 20])
    }

    func testMessagesWithoutAnAuthorAreKept() {
        let messages = [
            self.liveLocation(10, author: nil, timestamp: 100),
            self.liveLocation(20, author: nil, timestamp: 200),
        ]
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor(messages)), [10, 20])
    }

    func testMessagesPostedAsAChatAreKept() {
        let channel = TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5)),
            accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0,
            participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        let messages = [
            self.liveLocation(10, author: channel, timestamp: 100),
            self.liveLocation(20, author: channel, timestamp: 200),
        ]
        XCTAssertEqual(self.ids(newestLiveLocationPerAuthor(messages)), [10, 20])
    }
}
