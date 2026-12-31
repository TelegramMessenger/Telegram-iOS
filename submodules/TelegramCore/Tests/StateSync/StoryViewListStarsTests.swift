import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// Who bought a story and the Stars each viewer sent, in the list of its viewers, and the orders of that list.
final class StoryViewListStarsTests: StateSyncTestCase {
    private typealias Item = EngineStoryViewListContext.Item

    private func viewer(_ id: Int64, paidReactionCount: Int64?, bought: Bool = false) -> Item.View? {
        let peerId = self.seedUserChat(id)
        return self.fixture.transaction { transaction -> Item.View? in
            guard let peer = transaction.getPeer(peerId) else {
                return nil
            }
            let view = Api.StoryView.Cons_storyView(flags: (1 << 2) | (paidReactionCount == nil ? 0 : 1 << 3) | (bought ? 1 << 4 : 0), userId: id, date: 1000, reaction: .reactionEmoji(.init(emoticon: "❤")), paidReactionCount: paidReactionCount)
            return Item.View(apiStoryView: view, peer: EnginePeer(peer), transaction: transaction)
        } ?? nil
    }

    func testAViewersStarsAreInTheList() throws {
        let sender = try XCTUnwrap(self.viewer(200, paidReactionCount: 500))
        XCTAssertEqual(sender.paidReactionCount, 500)
        XCTAssertEqual(sender.reaction, .builtin("❤"))
        XCTAssertEqual(sender.timestamp, 1000)
        XCTAssertEqual(Item.view(sender).paidReactionCount, 500)

        let other = try XCTUnwrap(self.viewer(201, paidReactionCount: nil))
        XCTAssertEqual(other.paidReactionCount, 0)
    }

    func testWhoBoughtTheStoryIsInTheList() throws {
        let buyer = try XCTUnwrap(self.viewer(200, paidReactionCount: nil, bought: true))
        XCTAssertTrue(buyer.isPaidUnlocked)
        XCTAssertTrue(Item.view(buyer).isPaidUnlocked)

        let other = try XCTUnwrap(self.viewer(201, paidReactionCount: 500))
        XCTAssertFalse(other.isPaidUnlocked)
    }

    private func item(_ id: Int64, timestamp: Int32, reaction: MessageReaction.Reaction? = nil, stars: Int64 = 0, bought: Bool = false) -> Item {
        let user = TelegramUser(id: PaidStoryFixtures.peer(id), accessHash: nil, firstName: "User \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return .view(Item.View(peer: .user(user), timestamp: timestamp, storyStats: nil, reaction: reaction, reactionFile: nil, paidReactionCount: stars, isPaidUnlocked: bought))
    }

    // The server's groups, each by date: a long list comes in its order, and a short one must not come in another.
    func testReactionsFirstDoesNotCountTheStars() {
        let items = [
            self.item(1, timestamp: 100),
            self.item(2, timestamp: 90, reaction: .builtin("❤")),
            self.item(3, timestamp: 80, stars: 10),
            self.item(4, timestamp: 70, reaction: .builtin("❤"), stars: 500),
            self.item(5, timestamp: 95, reaction: .builtin("❤"))
        ]
        XCTAssertEqual(EngineStoryViewListContext.reactionsFirst(items).map(\.peer.id), [3, 4, 5, 2, 1].map(PaidStoryFixtures.peer))
    }

    func testBuyersComeFirst() {
        let items = [
            self.item(1, timestamp: 100, reaction: .builtin("❤"), stars: 500),
            self.item(2, timestamp: 70, bought: true),
            self.item(3, timestamp: 95),
            self.item(4, timestamp: 80, reaction: .builtin("❤"), bought: true)
        ]
        XCTAssertEqual(EngineStoryViewListContext.unlocksFirst(items).map(\.peer.id), [4, 2, 1, 3].map(PaidStoryFixtures.peer))
    }

    func testStarsAndAPurchaseMakeARowDiffer() {
        XCTAssertNotEqual(self.item(1, timestamp: 100), self.item(1, timestamp: 100, stars: 1))
        XCTAssertNotEqual(self.item(1, timestamp: 100), self.item(1, timestamp: 100, bought: true))
    }

    // MARK: - The list itself, over a scripted server

    private let method = "stories.getStoryViewsList"
    private var account: Account!

    override func tearDown() {
        self.account = nil
        super.tearDown()
    }

    private func launchAccount() {
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: StateSyncFixture.accountPeerId, accessHash: 1, firstName: "Author")])
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "ios", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .never(), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: UnusedEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false)
        // The account's own managers keep signals of its Postbox running for as long as the process does.
        self.retainedPostboxAtCloseReason = "a whole Account was built over it"
        self.account = Account(accountManager: self.fixture.accountManager, id: AccountRecordId(rawValue: 1), basePath: self.fixture.basePath, testingEnvironment: false, postbox: self.fixture.postbox, network: self.network, networkArguments: arguments, peerId: StateSyncFixture.accountPeerId, auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), supplementary: true, isSupportUser: false, syncCoreVariant: StateSyncFixture.variant)
    }

    private func list(_ sortMode: EngineStoryViewListContext.SortMode, listMode: EngineStoryViewListContext.ListMode = .everyone, searchQuery: String? = nil, parent: EngineStoryViewListContext? = nil) -> EngineStoryViewListContext {
        let views = EngineStoryItem.Views(seenCount: 5, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], topReactors: [], paidUnlocksCount: 2, hasList: true)
        return EngineStoryViewListContext(account: self.account, peerId: StateSyncFixture.accountPeerId, storyId: 1, views: views, listMode: listMode, sortMode: sortMode, searchQuery: searchQuery, parentSource: parent)
    }

    /// The list once it is there. It lives on the main queue, which this lets run.
    private func loaded(_ list: EngineStoryViewListContext, count: Int, file: StaticString = #filePath, line: UInt = #line) -> EngineStoryViewListContext.State? {
        let states = self.fixture.observe(list.state)
        self.fixture.eventually(file: file, line: line) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            return states.values.last?.items.count == count
        }
        return states.values.last
    }

    private func answer(_ views: [(id: Int64, date: Int32, isReaction: Bool, stars: Int64?, isBought: Bool)], count: Int? = nil, nextOffset: String? = nil) -> ScriptedAnswer {
        return .result(Api.stories.StoryViewsList.storyViewsList(.init(flags: nextOffset != nil ? 1 << 0 : 0, count: Int32(count ?? views.count), viewsCount: Int32(count ?? views.count), forwardsCount: 0, reactionsCount: Int32(views.filter(\.isReaction).count), views: views.map { view in
            return .storyView(.init(flags: (view.isReaction ? 1 << 2 : 0) | (view.stars != nil ? 1 << 3 : 0) | (view.isBought ? 1 << 4 : 0), userId: view.id, date: view.date, reaction: view.isReaction ? .reactionEmoji(.init(emoticon: "❤")) : nil, paidReactionCount: view.stars))
        }, chats: [], users: [], nextOffset: nextOffset)))
    }

    private var requestFlags: [Int32] {
        return self.server.requests.filter { $0.name == self.method }.map { request in
            // The constructor, then the flags.
            return request.payload.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int32.self) }
        }
    }

    // A paid story without a named order comes in "Unlocks First" on layer 240, so the newest first has to be asked for.
    func testTheRequestNamesTheOrder() {
        self.launchAccount()
        self.server.always(self.method, { _ in self.answer([]) })
        var lists: [EngineStoryViewListContext] = []
        for (sortMode, listMode, query, flags) in [
            (.unlocksFirst, .everyone, nil, 1 << 4),
            (.reactionsFirst, .everyone, nil, 1 << 2),
            (.recentFirst, .everyone, nil, 1 << 5),
            (.unlocksFirst, .contacts, "a", 1 << 0 | 1 << 1 | 1 << 4)
        ] as [(EngineStoryViewListContext.SortMode, EngineStoryViewListContext.ListMode, String?, Int32)] {
            let sent = self.requestFlags.count
            lists.append(self.list(sortMode, listMode: listMode, searchQuery: query))
            self.fixture.eventually {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                return self.requestFlags.count == sent + 1
            }
            XCTAssertEqual(self.requestFlags.last, flags, "\(sortMode)")
        }
        withExtendedLifetime(lists) {}
    }

    func testAShortListIsPutInTheOtherOrdersOnTheDevice() {
        self.launchAccount()
        for id in 200 ... 204 {
            _ = self.seedUserChat(Int64(id))
        }
        // As the server sends them for "Unlocks First".
        self.server.on(self.method, self.answer([
            (200, 30, false, nil, true), (204, 20, true, 100, true), (203, 95, false, nil, false), (201, 90, true, nil, false), (202, 40, false, 10, false)
        ]))
        func peers(_ ids: [Int64]) -> [EnginePeer.Id] {
            return ids.map(StateSyncFixture.userPeerId)
        }
        let unlocks = self.list(.unlocksFirst)
        let state = self.loaded(unlocks, count: 5)
        XCTAssertEqual(state?.items.map(\.peer.id), peers([200, 204, 203, 201, 202]))
        XCTAssertEqual(state?.items.map(\.isPaidUnlocked), [true, true, false, false, false])
        // A buyer without a heart at the top does not end the count of hearts.
        XCTAssertEqual(state?.totalReactedCount, 2)

        let reactions = self.list(.reactionsFirst, parent: unlocks)
        XCTAssertEqual(self.loaded(reactions, count: 5)?.items.map(\.peer.id), peers([202, 204, 201, 203, 200]))
        let recent = self.list(.recentFirst, parent: unlocks)
        XCTAssertEqual(self.loaded(recent, count: 5)?.items.map(\.peer.id), peers([203, 201, 202, 200, 204]))
        XCTAssertEqual(self.requestFlags.count, 1)
        withExtendedLifetime([unlocks, reactions, recent]) {}
    }

    // The first page has the buyers, so the newest viewer may be on the second one.
    func testAnotherOrderOfAShortListLoadsAllOfIt() {
        self.launchAccount()
        for id in 200 ... 203 {
            _ = self.seedUserChat(Int64(id))
        }
        self.server.on(self.method, self.answer([(200, 30, false, nil, true), (201, 20, false, nil, true)], count: 4, nextOffset: "2"))
        self.server.on(self.method, self.answer([(203, 95, false, nil, false), (202, 90, true, nil, false)], count: 4))
        let unlocks = self.list(.unlocksFirst)
        XCTAssertEqual(self.loaded(unlocks, count: 2)?.totalCount, 4)

        let recent = self.list(.recentFirst, parent: unlocks)
        XCTAssertEqual(self.loaded(recent, count: 4)?.items.map(\.peer.id), [203, 202, 200, 201].map(StateSyncFixture.userPeerId))
        XCTAssertEqual(self.requestFlags, [1 << 4, 1 << 4])
        withExtendedLifetime([unlocks, recent]) {}
    }

    // A server that names a next page and sends nobody on it is not asked again and again.
    func testAnEmptyPageEndsTheLoading() {
        self.launchAccount()
        _ = self.seedUserChat(200)
        self.server.on(self.method, self.answer([(200, 30, false, nil, true)], count: 4, nextOffset: "1"))
        self.server.always(self.method, { _ in self.answer([], count: 4, nextOffset: "1") })
        let unlocks = self.list(.unlocksFirst)
        _ = self.loaded(unlocks, count: 1)
        let recent = self.list(.recentFirst, parent: unlocks)
        _ = self.loaded(recent, count: 1)
        self.fixture.eventually {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            return self.requestFlags.count == 2
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(self.requestFlags.count, 2)
        withExtendedLifetime([unlocks, recent]) {}
    }
}
