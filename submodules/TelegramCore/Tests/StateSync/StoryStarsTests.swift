import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// Stars to a story, against a scripted server: what is stored before, during and after a batch is sent.
final class StoryStarsTests: StateSyncTestCase {
    private let sendName = "stories.sendPaidReaction"
    private let userId: Int64 = 200
    private let channelId: Int64 = 300

    private var queue: Queue!
    private var context: StoryStarsContext!
    private var refreshed: Atomic<[StoryId]>!

    override func tearDown() {
        self.context = nil
        self.queue = nil
        super.tearDown()
    }

    private func makeContext(commitDelay: Double = 60.0) {
        let refreshed = Atomic<[StoryId]>(value: [])
        self.refreshed = refreshed
        let queue = Queue(name: "StoryStarsTests")
        self.queue = queue
        self.context = StoryStarsContext(queue: queue, accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager, commitDelay: commitDelay, refresh: { id in
            _ = refreshed.modify { $0 + [id] }
        })
    }

    private func onQueue<T>(_ f: @escaping (StoryStarsContext) -> T) -> T {
        var result: T!
        let context = self.context!
        self.queue.sync {
            result = f(context)
        }
        return result
    }

    private func send(_ id: StoryId, _ count: Int32) {
        XCTAssertEqual(self.onQueue { $0.add(id, count: count, privacy: nil) }, count)
        self.onQueue { $0.commit(id) }
    }

    private func pending(_ id: StoryId) -> PendingStoryStars? {
        return self.fixture.wait(self.context.pending(id)) ?? nil
    }

    private func ownTopPeer(_ count: Int32) -> ReactionsMessageAttribute.TopPeer {
        return ReactionsMessageAttribute.TopPeer(peerId: StateSyncFixture.accountPeerId, count: count, isTop: false, isMy: true, isAnonymous: false)
    }

    private func otherTopPeer(_ count: Int32) -> ReactionsMessageAttribute.TopPeer {
        return ReactionsMessageAttribute.TopPeer(peerId: StateSyncFixture.userPeerId(self.userId), count: count, isTop: true, isMy: false, isAnonymous: false)
    }

    /// A channel's story with 10 Stars, 2 of them this account's, and its heart; active and stored.
    private func storeChannelStory(_ peerId: PeerId) -> StoryId {
        let views = PaidStoryFixtures.views(reactions: [MessageReaction(value: .stars, count: 10, chosenOrder: -1), MessageReaction(value: .builtin("❤️"), count: 4, chosenOrder: 0)], topReactors: [self.otherTopPeer(8), self.ownTopPeer(2)])
        return self.store(peerId, PaidStoryFixtures.item(views: views, myReaction: .builtin("❤️"), myPaidReactionCount: 2))
    }

    private func store(_ peerId: PeerId, _ item: Stories.Item) -> StoryId {
        self.fixture.transaction { transaction -> Void in
            let value = Stories.StoredItem.item(item)
            transaction.setStoryItems(peerId: peerId, items: [StoryItemsTableEntry(value: CodableEntry(value)!, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: false, isLiveStream: false)])
        }
        return StoryId(peerId: peerId, id: item.id)
    }

    private func stored(_ id: StoryId) -> Stories.Item? {
        return self.fixture.transaction { transaction -> Stories.Item? in
            if case let .item(item)? = transaction.getStory(id: id)?.get(Stories.StoredItem.self) {
                return item
            }
            return nil
        } ?? nil
    }

    private func total(_ id: StoryId) -> Int32? {
        return self.stored(id)?.views?.reactions.first(where: { $0.value == .stars })?.count
    }

    private func answer() -> ScriptedAnswer {
        return .result(StateSyncApi.updates([], date: self.baseDate + 2, seq: 0))
    }

    private var sent: [ScriptedRequest] {
        return self.server.requests.filter { $0.name == self.sendName }
    }

    /// What the server says about the channel's story once it has `total` Stars, `own` of them this account's.
    private func apiStory(total: Int32, own: Int32, privacy: Api.PaidReactionPrivacy? = nil) -> Api.StoryItem {
        let views: Api.StoryViews = .storyViews(.init(flags: (1 << 3) | (1 << 5), viewsCount: 1, forwardsCount: nil, reactions: [.reactionCount(.init(flags: 0, chosenOrder: nil, reaction: .reactionPaid, count: total))], reactionsCount: nil, topReactors: [.messageReactor(.init(flags: (1 << 1) | (1 << 3), peerId: StateSyncApi.peerUser(StateSyncFixture.accountPeerId.id._internalGetInt64Value()), count: own))], paidUnlocksCount: nil, recentViewers: nil))
        return PaidStoryApi.story(media: PaidStoryApi.photo(id: 5), views: views, sentReaction: .reactionEmoji(.init(emoticon: "❤️")), sentPaidReactionCount: own, sentPaidReactionPrivacy: privacy)
    }

    func testPendingStarsAreNotInTheStoredCounts() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        XCTAssertNil(self.pending(id))
        XCTAssertEqual(self.onQueue { $0.add(id, count: 5, privacy: nil) }, 5)
        XCTAssertEqual(self.pending(id)?.undoable, 5)
        XCTAssertEqual(self.pending(id)?.sending, 0)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 0)
        XCTAssertNil(self.stored(id)?.views)
        XCTAssertTrue(self.onQueue { $0.undo(id) })
        XCTAssertEqual(self.pending(id)?.total, 0)
        self.onQueue { $0.commit(id) }
        self.server.flush()
        XCTAssertEqual(self.sent.count, 0)
    }

    func testTheDelaysEndSendsABatchAndEndsUndo() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext(commitDelay: 0.2)
        let id = self.store(user, PaidStoryFixtures.item())
        self.server.on(self.sendName, .hold)
        _ = self.onQueue { $0.add(id, count: 5, privacy: nil) }
        self.fixture.eventually { self.sent.count == 1 }
        XCTAssertFalse(self.onQueue { $0.undo(id) })
        XCTAssertEqual(self.pending(id)?.sending, 5)
        self.server.release(self.sendName, with: self.answer())
        self.fixture.eventually { self.stored(id)?.myPaidReactionCount == 5 }
    }

    func testAnAcceptedBatchMovesIntoTheStoredCounts() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        self.server.on(self.sendName, self.answer())
        let events = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()
        self.send(id, 5)
        self.fixture.eventually { self.pending(id)?.total == 0 }
        let item = self.stored(id)
        XCTAssertEqual(self.total(id), 15)
        XCTAssertEqual(item?.myPaidReactionCount, 7)
        XCTAssertEqual(item?.views?.topReactors, [self.otherTopPeer(8), self.ownTopPeer(7)])
        XCTAssertEqual(self.pending(id)?.added(toStored: 7), 0)
        XCTAssertEqual(self.pending(id)?.added(toStored: 2), 5, "a screen the stored story has not reached yet")
        self.fixture.eventually { !events.values.isEmpty }
        let updates = events.values.flatMap { $0 }
        XCTAssertEqual(updates.count, 1)
        guard case let .updateMyPaidReaction(peerId, storyId, stars, storedCount)? = updates.first else {
            return XCTFail("no event")
        }
        XCTAssertEqual(StoryId(peerId: peerId, id: storyId), id)
        XCTAssertEqual(stars.count, 5)
        XCTAssertEqual(storedCount, 7)
        XCTAssertEqual(self.refreshed.with { $0 }, [])
    }

    func testAPersonalStoryStoresOnlyMyCount() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.server.on(self.sendName, self.answer())
        self.send(id, 5)
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 5)
        XCTAssertNil(self.stored(id)?.views)
    }

    func testAnswersDuringTheSendAreNotCountedTwice() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        self.server.on(self.sendName, .hold)
        self.send(id, 5)
        self.fixture.eventually { self.sent.count == 1 }

        // The server has the batch already; its answer to the batch is still on its way.
        self.server.push(StateSyncApi.updates([.updateStory(.init(peer: StateSyncApi.peerChannel(self.channelId), story: self.apiStory(total: 15, own: 7, privacy: .paidReactionPrivacyAnonymous)))], chats: [StateSyncApi.broadcastChannel(id: self.channelId)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.server.droppedPushes, 0)
        XCTAssertEqual((self.stored(id)?.media as? TelegramMediaImage)?.imageId.id, 5, "the update itself was not applied")
        XCTAssertEqual(self.total(id), 10)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 2)
        XCTAssertEqual(self.stored(id)?.views?.topReactors, [self.otherTopPeer(8), self.ownTopPeer(2)])
        XCTAssertNil(self.stored(id)?.myPaidReactionPrivacy)
        XCTAssertEqual(self.refreshed.with { $0 }, [])

        self.server.release(self.sendName, with: self.answer())
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.total(id), 15)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 7)
        XCTAssertEqual(self.refreshed.with { $0 }, [id], "the counts that were not used are asked for again")

        // Nothing is on its way any more: the server's word is taken.
        self.server.push(StateSyncApi.updates([.updateStory(.init(peer: StateSyncApi.peerChannel(self.channelId), story: self.apiStory(total: 20, own: 7, privacy: .paidReactionPrivacyAnonymous)))], chats: [StateSyncApi.broadcastChannel(id: self.channelId)], date: self.baseDate + 3, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.total(id), 20)
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .anonymous)
    }

    func testARetryKeepsTheRandomId() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.server.on(self.sendName, .error(code: 500, text: "NETWORK"))
        self.server.on(self.sendName, self.answer())
        self.send(id, 5)
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.sent.count, 2)
        XCTAssertEqual(self.sent.first?.payload, self.sent.last?.payload)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 5)
    }

    func testAServerErrorRollsBack() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        let failures = self.fixture.observe(self.context.failures)
        self.server.on(self.sendName, .error(code: 400, text: "BALANCE_TOO_LOW"))
        let before = self.stored(id)
        self.send(id, 5)
        self.fixture.eventually { !failures.values.isEmpty }
        XCTAssertEqual(failures.values, [id])
        XCTAssertEqual(self.pending(id)?.total, 0)
        XCTAssertEqual(self.pending(id)?.added(toStored: 2), 0)
        XCTAssertEqual(self.stored(id), before)
        XCTAssertFalse(self.stateManager.storyStarsInFlight.contains(id))
    }

    func testStarsGivenDuringASendGoOutAfterIt() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.server.on(self.sendName, .hold)
        self.send(id, 5)
        self.fixture.eventually { self.sent.count == 1 }
        self.send(id, 3)
        self.server.flush()
        XCTAssertEqual(self.sent.count, 1)
        XCTAssertEqual(self.pending(id)?.sending, 8)
        self.server.on(self.sendName, self.answer())
        let done = Atomic<Bool>(value: false)
        let all = self.onQueue { $0.commitAll() }
        let disposable = all.start(completed: { _ = done.swap(true) })
        XCTAssertFalse(done.with { $0 })
        self.server.release(self.sendName, with: self.answer())
        self.fixture.eventually { done.with { $0 } }
        disposable.dispose()
        XCTAssertEqual(self.sent.count, 2)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 8)
    }

    private func updatePrivacy(_ id: StoryId, _ privacy: TelegramPaidReactionPrivacy, hasSent: Bool) {
        let done = Atomic<Bool>(value: false)
        let signal = self.onQueue { $0.updatePrivacy(id, privacy, hasSent: hasSent) }
        let disposable = signal.start(completed: { _ = done.swap(true) })
        self.fixture.eventually { done.with { $0 } }
        disposable.dispose()
    }

    private var privacyRequests: Int {
        return self.server.requests.filter { $0.name == "stories.togglePaidReactionPrivacy" }.count
    }

    private var defaultPrivacy: TelegramPaidReactionPrivacy? {
        return self.fixture.transaction { transaction -> TelegramPaidReactionPrivacy in
            return _internal_getStarsReactionDefaultPrivacy(transaction: transaction)
        }
    }

    /// Whether each request said whose name the Stars go out in: `flags.0`, the integer after the constructor's id.
    private var sentPrivacyFlags: [Bool] {
        return self.sent.map { $0.payload[$0.payload.startIndex + 4] & 1 != 0 }
    }

    /// The server applies a name to everything this account gave to the story. Viewers of a personal story are not told
    /// which one their Stars have, so a tap that chooses nothing says nothing: the default may be another story's choice.
    func testATapLeavesTheNameOfEarlierStarsAlone() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item(myPaidReactionCount: 3))
        self.server.on(self.sendName, self.answer())
        self.send(id, 1)
        self.fixture.eventually { self.stored(id)?.myPaidReactionCount == 4 }
        XCTAssertEqual(self.sentPrivacyFlags, [false])
        XCTAssertNil(self.stored(id)?.myPaidReactionPrivacy, "nothing said which name they have")
    }

    /// The name can have changed on another device since this copy was stored, so a tap does not repeat it to the server.
    func testATapKeepsTheKnownNameOfEarlierStars() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item(myPaidReactionCount: 3, myPaidReactionPrivacy: .anonymous))
        self.server.on(self.sendName, self.answer())
        self.send(id, 1)
        self.fixture.eventually { self.stored(id)?.myPaidReactionCount == 4 }
        XCTAssertEqual(self.sentPrivacyFlags, [false])
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .anonymous)
    }

    func testTheFirstStarsGoOutByTheDefault() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.updatePrivacy(id, .anonymous, hasSent: false)
        self.server.on(self.sendName, self.answer())
        self.send(id, 1)
        self.fixture.eventually { self.stored(id)?.myPaidReactionCount == 1 }
        XCTAssertEqual(self.sentPrivacyFlags, [true])
        let anonymous = Api.PaidReactionPrivacy.paidReactionPrivacyAnonymous
        let buffer = Buffer()
        anonymous.serialize(buffer, true)
        XCTAssertEqual(self.sent.first?.payload.suffix(4), buffer.makeData())
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .anonymous)
    }

    /// A story opened from a search: nothing tells whether it has earlier Stars.
    func testAStoryNoStoreHasIsNotGivenAPublicName() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = StoryId(peerId: user, id: 9)
        self.server.on(self.sendName, self.answer())
        self.server.on(self.sendName, self.answer())
        self.send(id, 1)
        self.fixture.eventually { self.sent.count == 1 && self.pending(id)?.total == 0 }
        self.updatePrivacy(id, .anonymous, hasSent: false)
        self.send(id, 1)
        self.fixture.eventually { self.sent.count == 2 && self.pending(id)?.total == 0 }
        XCTAssertEqual(self.sentPrivacyFlags, [false, true])
    }

    func testAChosenNameIsSentOverEarlierStars() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item(myPaidReactionCount: 3, myPaidReactionPrivacy: .anonymous))
        self.server.on(self.sendName, self.answer())
        XCTAssertEqual(self.onQueue { $0.add(id, count: 5, privacy: .default) }, 5)
        self.onQueue { $0.commit(id) }
        self.fixture.eventually { self.stored(id)?.myPaidReactionCount == 8 }
        XCTAssertEqual(self.sentPrivacyFlags, [true])
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .default)
    }

    /// A list of all stories, a profile's list and others store what the server sent without knowing about the batch.
    func testACopyThatHasTheBatchAlreadyIsNotCountedTwice() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        self.server.on(self.sendName, .hold)
        self.send(id, 5)
        self.fixture.eventually { self.sent.count == 1 }

        let views = PaidStoryFixtures.views(reactions: [MessageReaction(value: .stars, count: 15, chosenOrder: -1)], topReactors: [self.otherTopPeer(8), self.ownTopPeer(7)])
        _ = self.store(channel, PaidStoryFixtures.item(views: views, myPaidReactionCount: 7))

        self.server.release(self.sendName, with: self.answer())
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.total(id), 15)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 7)
        XCTAssertEqual(self.stored(id)?.views?.topReactors, [self.otherTopPeer(8), self.ownTopPeer(7)])
        XCTAssertEqual(self.refreshed.with { $0 }, [id], "a story somebody else stored meanwhile is asked for again")
    }

    func testPrivacyWithoutStarsIsOnlyTheDefault() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.updatePrivacy(id, .anonymous, hasSent: false)
        self.server.flush()
        XCTAssertEqual(self.privacyRequests, 0)
        XCTAssertEqual(self.defaultPrivacy, .anonymous)
    }

    func testPrivacyOfStarsAlreadyGiven() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        self.server.on("stories.togglePaidReactionPrivacy", .result(Api.Bool.boolTrue))
        self.updatePrivacy(id, .anonymous, hasSent: true)
        XCTAssertEqual(self.privacyRequests, 1)
        XCTAssertEqual(self.stored(id)?.views?.topReactors.first(where: { $0.isMy })?.isAnonymous, true)
        XCTAssertEqual(self.stored(id)?.views?.topReactors.first(where: { $0.isMy })?.count, 2)
        XCTAssertEqual(self.total(id), 10)
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .anonymous)
    }

    /// A personal story has no top senders, only the name itself.
    func testANewNameReachesAPersonalStoryAndTheLists() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item(myPaidReactionCount: 3, myPaidReactionPrivacy: .default))
        self.server.on("stories.togglePaidReactionPrivacy", .result(Api.Bool.boolTrue))
        let events = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()
        self.updatePrivacy(id, .anonymous, hasSent: true)
        XCTAssertEqual(self.privacyRequests, 1)
        XCTAssertEqual(self.stored(id)?.myPaidReactionPrivacy, .anonymous)
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 3)
        self.fixture.eventually { !events.values.isEmpty }
        guard case let .updateMyPaidReactionPrivacy(peerId, storyId, privacy)? = events.values.flatMap({ $0 }).last else {
            return XCTFail("no event")
        }
        XCTAssertEqual(StoryId(peerId: peerId, id: storyId), id)
        XCTAssertEqual(privacy, .anonymous)
    }

    /// The answer to a batch says nothing of a name chosen while it was on its way.
    func testANameChosenDuringASendIsAskedForAgain() {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        self.makeContext()
        let id = self.store(user, PaidStoryFixtures.item())
        self.server.on(self.sendName, .hold)
        self.server.on("stories.togglePaidReactionPrivacy", .result(Api.Bool.boolTrue))
        self.send(id, 5)
        self.fixture.eventually { self.sent.count == 1 }
        self.updatePrivacy(id, .anonymous, hasSent: false)
        XCTAssertEqual(self.privacyRequests, 1)
        self.server.release(self.sendName, with: self.answer())
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.stored(id)?.myPaidReactionCount, 5)
        XCTAssertEqual(self.refreshed.with { $0 }, [id])
    }

    func testTheHeartIsUntouched() {
        let channel = self.seedChannel(self.channelId, pts: 1, storedMessageId: nil)
        self.launchIdle()
        self.makeContext()
        let id = self.storeChannelStory(channel)
        self.server.on(self.sendName, self.answer())
        self.send(id, 5)
        self.fixture.eventually { self.pending(id)?.total == 0 }
        XCTAssertEqual(self.stored(id)?.myReaction, .builtin("❤️"))
        XCTAssertEqual(self.stored(id)?.views?.reactions.first(where: { $0.value == .builtin("❤️") }), MessageReaction(value: .builtin("❤️"), count: 4, chosenOrder: 0))
    }
}
