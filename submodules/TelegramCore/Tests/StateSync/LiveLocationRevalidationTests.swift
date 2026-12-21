import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getMessages = "messages.getMessages"

/// bugs.telegram.org c/56734: a contact stops sharing an indefinite live location, and the chat's live location
/// banner stays for good. Only the sender's stop edit ends an indefinite live location (it rewrites the period to end
/// then); a client that missed it, as a too-long difference drops the edits of its gap, kept the message active
/// forever. A chat that shows another person's live location now fetches it again and confirms it as a history fill
/// confirms its stored messages (`liveLocationMessageIdsToRevalidate`, `_internal_refreshLiveLocationMessages`), asking
/// again after a transient error for as long as its banner or map shows it (`LiveLocationRevalidations`).
final class LiveLocationRevalidationTests: StateSyncTestCase {
    private let senderId: Int64 = 500

    private func liveMedia(period: Int32) -> Api.MessageMedia {
        return .messageMediaGeoLive(.init(flags: 0, geo: .geoPoint(.init(flags: 0, long: 37.62, lat: 55.75, accessHash: 0, accuracyRadius: nil)), heading: nil, period: period, proximityNotificationRadius: nil))
    }

    private func liveLocationMessage(_ id: Int32, period: Int32) -> Api.Message {
        return StateSyncApi.privateMessage(id: id, peerUserId: self.senderId, fromUserId: self.senderId, date: self.baseDate, text: "", media: self.liveMedia(period: period))
    }

    private func storeIndefiniteLiveLocation(_ peerId: PeerId, _ id: Int32) {
        let map = TelegramMediaMap(latitude: 55.75, longitude: 37.62, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: liveLocationIndefinitePeriod)
        self.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate, authorId: peerId, text: "", media: [map])
    }

    private func storedPeriod(_ id: MessageId) -> Int32? {
        return self.fixture.message(id)?.media.compactMap({ $0 as? TelegramMediaMap }).first?.liveBroadcastingTimeout
    }

    private func refresh(_ ids: [MessageId]) -> Signal<Void, NoError> {
        return _internal_refreshLiveLocationMessages(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, messageIds: ids)
    }

    private func answer(_ messages: [Api.Message]) -> ScriptedAnswer {
        return .result(StateSyncApi.messages(messages, users: [StateSyncApi.user(id: self.senderId, firstName: "U\(self.senderId)")]))
    }

    private func requestCount(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// The log index of the latest request named `name`, as `ScriptedServer.cancelled` reports it.
    private func latestRequestIndex(_ name: String) -> Int {
        return self.server.requests.last(where: { $0.name == name })!.index
    }

    /// Held for the test, as the view tracker holds it: released, it cancels its requests.
    private var revalidations: LiveLocationRevalidations?

    private func makeRevalidations() -> LiveLocationRevalidations {
        let revalidations = LiveLocationRevalidations(queue: Queue(name: "LiveLocationRevalidationTests"), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        self.revalidations = revalidations
        // Teardown blocks run before the fixture closes the Postbox, which must not be held then.
        self.addTeardownBlock {
            self.revalidations = nil
        }
        return revalidations
    }

    /// The reported case: the stop never arrived here, so the stored message is still indefinite. The server's
    /// version, stopped, replaces it, and the live location is no longer active.
    func testTheRefetchAppliesAStopThisClientMissed() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))

        let _ = self.fixture.wait(self.refresh([self.messageId(peerId, 10)]))

        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 1)
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600, "the server's stopped period was not stored")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 10))?.flags.contains(.Incoming), true)
    }

    /// The stop arrives while the refetch is in flight, and the answer predates it: the stop is kept.
    func testAStopReceivedWhileTheRefetchIsInFlightIsKept() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .hold)

        let results = self.fixture.observe(self.refresh([self.messageId(peerId, 10)]))
        XCTAssertTrue(self.server.waitForRequest(getMessages), "no refetch was sent: \(self.server.requestNames)")

        self.server.push(StateSyncApi.updates([
            .updateEditMessage(.init(message: self.liveLocationMessage(10, period: 3600), pts: 101, ptsCount: 1))
        ], users: [StateSyncApi.user(id: self.senderId, firstName: "U\(self.senderId)")], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600, "precondition: the stop was applied")

        XCTAssertTrue(self.server.release(getMessages, with: self.answer([self.liveLocationMessage(10, period: liveLocationIndefinitePeriod)])))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600, "the refetch's older answer undid the stop")
    }

    /// The sender deleted the live location, and this client missed the deletion too: the server answers
    /// `messageEmpty`, and the message is deleted as a received deletion deletes it.
    func testALiveLocationTheServerNoLongerHasIsDeleted() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, self.answer([.messageEmpty(.init(flags: 0, id: 10, peerId: nil))]))

        let _ = self.fixture.wait(self.refresh([self.messageId(peerId, 10)]))

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 10)), "a live location the server no longer has stayed")
    }

    /// In a channel (a supergroup's live location) the refetch goes through `channels.getMessages`; a message left
    /// out of the answer is gone.
    func testAChannelsLiveLocationIsFetchedThroughTheChannel() {
        let channelId = self.seedChannel(700, pts: 10, storedMessageId: nil)
        self.launchIdle()
        let map = TelegramMediaMap(latitude: 55.75, longitude: 37.62, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: liveLocationIndefinitePeriod)
        self.fixture.storeMessage(peerId: channelId, id: 5, timestamp: self.baseDate, authorId: StateSyncFixture.userPeerId(self.senderId), text: "", media: [map])
        self.server.on("channels.getMessages", .result(StateSyncApi.channelMessages(pts: 10, [])))

        let _ = self.fixture.wait(self.refresh([self.messageId(channelId, 5)]))

        XCTAssertEqual(self.server.requestNames.filter { $0 == "channels.getMessages" }.count, 1)
        XCTAssertNil(self.fixture.message(self.messageId(channelId, 5)))
    }

    /// A channel post the server still has is stored again with the pts of the answer, as a channel's history fill
    /// stores it, so the channel's validation does not take it for unverified.
    func testAChannelsRefetchedLiveLocationCarriesTheAnswersPts() {
        let channelId = self.seedChannel(700, pts: 10, storedMessageId: nil)
        self.launchIdle()
        let map = TelegramMediaMap(latitude: 55.75, longitude: 37.62, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: liveLocationIndefinitePeriod)
        self.fixture.storeMessage(peerId: channelId, id: 5, timestamp: self.baseDate, authorId: StateSyncFixture.userPeerId(self.senderId), text: "", media: [map])
        let stopped: Api.Message = .message(.init(flags: 1 << 9 | 1 << 8, flags2: 0, id: 5, fromId: StateSyncApi.peerUser(self.senderId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(700), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate, message: "", transcriptionTimestamps: nil, media: self.liveMedia(period: 3600), replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.server.on("channels.getMessages", .result(StateSyncApi.channelMessages(pts: 12, [stopped], chats: [StateSyncApi.broadcastChannel(id: 700)], users: [StateSyncApi.user(id: self.senderId)])))

        let _ = self.fixture.wait(self.refresh([self.messageId(channelId, 5)]))

        XCTAssertEqual(self.storedPeriod(self.messageId(channelId, 5)), 3600, "the server's stopped period was not stored")
        let version = self.fixture.message(self.messageId(channelId, 5))?.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first
        XCTAssertEqual(version?.pts, 12)
    }

    /// A definite error is not an answer about the message: the live location is left as it is (invariant 14), and the
    /// refetch ends without asking again (invariant 12).
    func testADefiniteErrorChangesNothingAndIsNotAskedAgain() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .error(code: 400, text: "MSG_ID_INVALID"))

        let _ = self.fixture.wait(self.refresh([self.messageId(peerId, 10)]))

        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 1)
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), liveLocationIndefinitePeriod)
    }

    /// A transient error changes nothing and is asked again (invariant 12): the next answer applies the stop.
    func testATransientErrorIsAskedAgain() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL"))
        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))

        let _ = self.fixture.wait(self.refresh([self.messageId(peerId, 10)]))

        XCTAssertEqual(self.requestCount(getMessages), 2)
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600)
    }

    /// The stop arrives between a failed attempt and the one that answers, and the answer predates it: the stop is
    /// kept, as every attempt is checked against the version read before the first.
    func testAStopReceivedBetweenTwoAttemptsIsKept() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL"))
        self.server.on(getMessages, .hold)

        let results = self.fixture.observe(self.refresh([self.messageId(peerId, 10)]))
        XCTAssertTrue(self.server.waitForRequest(getMessages, count: 2), "the refetch was not asked again: \(self.server.requestNames)")

        self.server.push(StateSyncApi.updates([
            .updateEditMessage(.init(message: self.liveLocationMessage(10, period: 3600), pts: 101, ptsCount: 1))
        ], users: [StateSyncApi.user(id: self.senderId, firstName: "U\(self.senderId)")], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600, "precondition: the stop was applied")

        XCTAssertTrue(self.server.release(getMessages, with: self.answer([self.liveLocationMessage(10, period: liveLocationIndefinitePeriod)])))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), 3600, "the retried refetch's older answer undid the stop")
    }

    /// The refetch updates what is stored and adds nothing: a message not stored here is not even asked for.
    func testTheRefetchStoresNoMessageThatIsNotStored() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.server.on(getMessages, self.answer([self.liveLocationMessage(11, period: liveLocationIndefinitePeriod)]))

        let _ = self.fixture.wait(self.refresh([self.messageId(peerId, 11)]))

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 11)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 0)
    }

    // MARK: - Observers (`LiveLocationRevalidations`)

    /// The banner and the map of one chat show the same stale live location: one refetch serves both, and once it has
    /// answered neither asks again within `liveLocationRevalidationInterval`.
    func testObserversShowingOneLiveLocationShareOneRefetch() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()
        let map = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        revalidations.update(observer: map, messageIds: [self.messageId(peerId, 10)])
        self.fixture.eventually { self.storedPeriod(self.messageId(peerId, 10)) == 3600 }
        Thread.sleep(forTimeInterval: 0.3)
        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        revalidations.update(observer: map, messageIds: [self.messageId(peerId, 10)])
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.requestCount(getMessages), 1)
    }

    /// The chat is closed while its refetch is in flight: the refetch is cancelled, and nothing records it, so the
    /// chat's next open asks at once.
    func testARefetchNoChatShowsIsCancelledAndAskedAgainWhenOneShowsIt() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .hold)
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        XCTAssertTrue(self.server.waitForRequest(getMessages), "no refetch was sent: \(self.server.requestNames)")
        let held = self.latestRequestIndex(getMessages)
        revalidations.removeObserver(banner)
        self.fixture.eventually { self.server.cancelled.contains(held) }
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), liveLocationIndefinitePeriod)

        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))
        let reopened = revalidations.addObserver()
        revalidations.update(observer: reopened, messageIds: [self.messageId(peerId, 10)])
        self.fixture.eventually { self.storedPeriod(self.messageId(peerId, 10)) == 3600 }
        XCTAssertEqual(self.requestCount(getMessages), 2)
    }

    /// The map closes while the banner still shows the live location: its refetch goes on.
    func testARefetchGoesOnWhileAnotherObserverShowsIt() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .hold)
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()
        let map = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        revalidations.update(observer: map, messageIds: [self.messageId(peerId, 10)])
        XCTAssertTrue(self.server.waitForRequest(getMessages), "no refetch was sent: \(self.server.requestNames)")
        let held = self.latestRequestIndex(getMessages)
        revalidations.removeObserver(map)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(self.server.cancelled.contains(held), "the refetch was cancelled while the banner shows the live location")

        XCTAssertTrue(self.server.release(getMessages, with: self.answer([self.liveLocationMessage(10, period: 3600)])))
        self.fixture.eventually { self.storedPeriod(self.messageId(peerId, 10)) == 3600 }
        XCTAssertEqual(self.requestCount(getMessages), 1)
    }

    /// The banner stays but no longer shows the live location stale (its position arrived again): nothing needs the
    /// refetch, and it is cancelled.
    func testARefetchIsCancelledOnceItsObserverNoLongerShowsItStale() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .hold)
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        XCTAssertTrue(self.server.waitForRequest(getMessages), "no refetch was sent: \(self.server.requestNames)")
        let held = self.latestRequestIndex(getMessages)
        revalidations.update(observer: banner, messageIds: [])

        self.fixture.eventually { self.server.cancelled.contains(held) }
        XCTAssertEqual(self.requestCount(getMessages), 1)
    }

    /// A view's last emission can race the disposal of its subscription: what it reports after the observer is removed
    /// starts nothing, as nothing would remove it again.
    func testAnUpdateAfterItsObserverIsRemovedIsIgnored() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()

        revalidations.removeObserver(banner)
        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.requestCount(getMessages), 0)
    }

    /// The owner, 2026-11-24: a refetch that fails is retried while the banner or the map shows the live location.
    func testAFailingRefetchIsAskedAgainWhileAChatShowsIt() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL"))
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL"))
        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])

        self.fixture.eventually { self.storedPeriod(self.messageId(peerId, 10)) == 3600 }
        XCTAssertEqual(self.requestCount(getMessages), 3)
    }

    /// ... and stops once nothing shows it: the attempt in flight is cancelled and none follows. The next banner or map
    /// to show it asks at once.
    func testAFailingRefetchStopsOnceNoChatShowsIt() {
        let peerId = self.seedUserChat(self.senderId)
        self.launchIdle()
        self.storeIndefiniteLiveLocation(peerId, 10)
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL"))
        self.server.on(getMessages, .hold)
        let revalidations = self.makeRevalidations()
        let banner = revalidations.addObserver()

        revalidations.update(observer: banner, messageIds: [self.messageId(peerId, 10)])
        XCTAssertTrue(self.server.waitForRequest(getMessages, count: 2), "the refetch was not asked again: \(self.server.requestNames)")
        let held = self.latestRequestIndex(getMessages)
        revalidations.removeObserver(banner)
        self.fixture.eventually { self.server.cancelled.contains(held) }
        // Longer than the next attempt's backoff (0.4 s).
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertEqual(self.requestCount(getMessages), 2)
        XCTAssertEqual(self.storedPeriod(self.messageId(peerId, 10)), liveLocationIndefinitePeriod)

        self.server.on(getMessages, self.answer([self.liveLocationMessage(10, period: 3600)]))
        let reopened = revalidations.addObserver()
        revalidations.update(observer: reopened, messageIds: [self.messageId(peerId, 10)])
        self.fixture.eventually { self.storedPeriod(self.messageId(peerId, 10)) == 3600 }
        XCTAssertEqual(self.requestCount(getMessages), 3)
    }
}

/// Which of a chat's active live locations it fetches again: other people's, still running for long, that have not
/// been updated for a while.
final class LiveLocationRevalidationSelectionTests: XCTestCase {
    private let now: Int32 = 1_700_000_000
    private let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1000))
    private let senderPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))

    private func user(_ id: PeerId) -> TelegramUser {
        return TelegramUser(
            id: id, accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
    }

    private func liveLocation(_ id: Int32, chatId: PeerId? = nil, authorId: PeerId? = nil, incoming: Bool = true, sentAgo: Int32 = 60 * 60, editedAgo: Int32? = nil, period: Int32 = liveLocationIndefinitePeriod, namespace: MessageId.Namespace = Namespaces.Message.Cloud) -> Message {
        var attributes: [MessageAttribute] = []
        if let editedAgo {
            attributes.append(EditedMessageAttribute(date: self.now - editedAgo, isHidden: false))
        }
        let map = TelegramMediaMap(latitude: 55.75, longitude: 37.62, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: period)
        return Message(
            stableId: UInt32(id),
            stableVersion: 0,
            id: MessageId(peerId: chatId ?? self.senderPeerId, namespace: namespace, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: self.now - sentAgo,
            flags: incoming ? [.Incoming] : [],
            tags: [.liveLocation],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: self.user(authorId ?? self.senderPeerId),
            text: "",
            attributes: attributes,
            media: [map],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    private func selected(_ messages: [Message]) -> [Int32] {
        return liveLocationMessageIdsToRevalidate(messages, accountPeerId: self.accountPeerId, timestamp: self.now).map { $0.id }
    }

    func testAnIndefiniteLiveLocationNotUpdatedForAWhileIsFetchedAgain() {
        XCTAssertEqual(self.selected([self.liveLocation(1)]), [1])
        XCTAssertEqual(self.selected([self.liveLocation(1, editedAgo: liveLocationRevalidationInterval)]), [1])
    }

    /// Its position keeps arriving, so it is not stopped.
    func testARecentlyUpdatedLiveLocationIsNotFetched() {
        XCTAssertEqual(self.selected([self.liveLocation(1, editedAgo: liveLocationRevalidationInterval - 1)]), [])
        XCTAssertEqual(self.selected([self.liveLocation(1, sentAgo: 60)]), [])
    }

    /// A timed live location is fetched while it has long to run; near its end it ends by itself.
    func testATimedLiveLocationIsFetchedOnlyWhileItHasLongToRun() {
        let longPeriod: Int32 = 8 * 60 * 60
        XCTAssertEqual(self.selected([self.liveLocation(1, period: longPeriod)]), [1])
        let endingSoon = self.liveLocation(1, sentAgo: longPeriod - liveLocationRevalidationMinimumRemaining, period: longPeriod)
        XCTAssertEqual(self.selected([endingSoon]), [])
    }

    func testTheAccountsOwnLiveLocationIsNotFetched() {
        XCTAssertEqual(self.selected([self.liveLocation(1, incoming: false)]), [])
        XCTAssertEqual(self.selected([self.liveLocation(1, authorId: self.accountPeerId)]), [])
    }

    /// Secret chats and local messages have nothing on the server to fetch.
    func testOnlyCloudMessagesAreFetched() {
        let secretChatId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(3))
        XCTAssertEqual(self.selected([self.liveLocation(1, chatId: secretChatId)]), [])
        XCTAssertEqual(self.selected([self.liveLocation(1, namespace: Namespaces.Message.Local)]), [])
    }

    func testAGroupsLiveLocationsAreSelectedOneByOne() {
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(4))
        let messages = [
            self.liveLocation(1, chatId: groupId),
            self.liveLocation(2, chatId: groupId, editedAgo: 10),
            self.liveLocation(3, chatId: groupId, authorId: self.accountPeerId, incoming: false),
            self.liveLocation(4, chatId: groupId, editedAgo: 60 * 60)
        ]
        XCTAssertEqual(self.selected(messages), [1, 4])
    }
}
