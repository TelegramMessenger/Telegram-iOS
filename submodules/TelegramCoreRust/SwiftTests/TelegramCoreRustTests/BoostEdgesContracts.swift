import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private struct BoosterCacheFixture: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let flags: Int32
        let id: String
        let peerId: Int64?
        let date: Int32
        let expires: Int32
        let multiplier: Int32
        let stars: Int64?
        let slug: String?
        let channelPeerId: Int64
        let giveawayMessageId: Int32?
    }

    let boosts: [Entry]
    let count: Int32
}

final class BoostEdgesContracts: OfflineAccountCase {
    private let statusMethod = "premium.getBoostsStatus"
    private let myMethod = "premium.getMyBoosts"
    private let applyMethod = "premium.applyBoost"
    private let listMethod = "premium.getBoostsList"

    func testBoostStatusDecodesOptionalThresholdsAudienceAndBothGiveawayPrizes() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(21)
            try seed([channel], cached: [channel.id: CachedChannelData().withUpdatedAppliedBoosts(7)], in: account)
            let peers = TelegramEngine(account: account).peers
            let premium = wireWords(0xb2539d54) + wireLong(9_007_199_254_740_991) + wireWords(6, 5, 150)
            let stars = wireWords(0x9a9d77e0) + wireLong(9_007_199_254_740_993) + wireLong(9_007_199_254_741_009)
                + wireWords(3, 12, 160)
            let audience = wireWords(0xcbce2fe0) + wireLong(Int64(bitPattern: 13.5.bitPattern)) + wireLong(Int64(bitPattern: 90.0.bitPattern))
            let detailed = wireWords(0x4959427a, 31, 2, 11, 19, 7, 25) + audience + tlText("https://t.me/boost/fixture")
            let full = detailed + wireVector([premium, stars]) + wireVector([wireWords(8), wireWords(3)])
            let minimal = wireWords(0x4959427a, 0, 5, 61, 72) + tlText("maximum")
            script.enqueue(statusMethod, [.value(full), .value(minimal), .error("CHANNEL_PRIVATE")])
            XCTAssertNil(try first(peers.getChannelBoostStatus(peerId: channelId(999))))
            let result = try XCTUnwrap(first(peers.getChannelBoostStatus(peerId: channel.id)))
            XCTAssertEqual(result.level, 2)
            XCTAssertEqual(result.currentLevelBoosts, 11)
            XCTAssertEqual(result.boosts, 19)
            XCTAssertEqual(result.giftBoosts, 7)
            XCTAssertEqual(result.nextLevelBoosts, 25)
            XCTAssertEqual(result.premiumAudience, .init(value: 13.5, total: 90))
            XCTAssertEqual(result.url, "https://t.me/boost/fixture")
            XCTAssertTrue(result.boostedByMe)
            XCTAssertEqual(result.prepaidGiveaways, [
                PrepaidGiveaway(id: 9_007_199_254_740_991, prize: .premium(months: 6), quantity: 5, date: 150),
                PrepaidGiveaway(id: 9_007_199_254_740_993, prize: .stars(stars: 9_007_199_254_741_009, boosts: 12), quantity: 3, date: 160)
            ])
            let terminal = try XCTUnwrap(first(peers.getChannelBoostStatus(peerId: channel.id)))
            XCTAssertEqual(terminal, ChannelBoostStatus(level: 5, boosts: 72, giftBoosts: nil, currentLevelBoosts: 61,
                nextLevelBoosts: nil, premiumAudience: nil, url: "maximum", prepaidGiveaways: [], boostedByMe: false))
            XCTAssertNil(try first(peers.getChannelBoostStatus(peerId: channel.id)))
            XCTAssertEqual(try channelCache(channel.id, in: account)?.appliedBoosts, 7)
            XCTAssertEqual(script.payloads(statusMethod), Array(repeating: wireWords(0x042f1f61) + inputChannel(21), count: 3))
        }
    }

    func testMyBoostsResolveStoredAndReturnedPeersWithoutChangingAppliedCounts() throws {
        try withAccount { account, script in
            let stored = fixtureChannel(31)
            try seed([stored], cached: [stored.id: CachedChannelData().withUpdatedAppliedBoosts(4)], in: account)
            let peers = TelegramEngine(account: account).peers
            let rows = [
                myBoost(slot: 9, peer: channelPeer(31), date: 70, expires: 170, cooldown: 120),
                myBoost(slot: 2, peer: channelPeer(32), date: 72, expires: 172),
                myBoost(slot: 5, peer: userPeer(33), date: 75, expires: 175),
                myBoost(slot: 7, peer: channelPeer(34), date: 77, expires: 177, cooldown: 127),
                myBoost(slot: 4, date: 74, expires: 174)
            ]
            script.enqueue(myMethod, [
                .value(myBoosts(rows, chats: [channelWire(32, title: "Returned channel")], users: [userWire(33, name: "Returned user")])),
                .error("PREMIUM_ACCOUNT_REQUIRED"), .value(myBoosts([]))
            ])
            let result = try XCTUnwrap(first(peers.getMyBoostStatus()))
            XCTAssertEqual(result.boosts.map(\.slot), [9, 2, 5, 7, 4])
            XCTAssertEqual(result.boosts.map { $0.peer?.id }, [stored.id, channelId(32), PeerId(33), nil, nil])
            XCTAssertEqual(result.boosts.map(\.date), [70, 72, 75, 77, 74])
            XCTAssertEqual(result.boosts.map(\.expires), [170, 172, 175, 177, 174])
            XCTAssertEqual(result.boosts.map(\.cooldownUntil), [120, nil, nil, 127, nil])
            let saved = try first(account.postbox.transaction { transaction in
                (transaction.getPeer(self.channelId(32)) as? TelegramChannel, transaction.getPeer(PeerId(33)) as? TelegramUser)
            })
            XCTAssertEqual(saved.0?.title, "Returned channel")
            XCTAssertEqual(saved.1?.firstName, "Returned user")
            XCTAssertEqual(try channelCache(stored.id, in: account)?.appliedBoosts, 4)
            XCTAssertNil(try channelCache(channelId(32), in: account))
            XCTAssertNil(try first(peers.getMyBoostStatus()))
            XCTAssertEqual(try first(peers.getMyBoostStatus())?.boosts, [])
            XCTAssertEqual(script.payloads(myMethod), Array(repeating: wireWords(0x0be77b4a), count: 3))
        }
    }

    func testApplyBoostPassesSlotsVerbatimAndUpdatesAllResolvedChannelCounts() throws {
        try withAccount { account, script in
            let target = fixtureChannel(41)
            let untouched = fixtureChannel(43)
            try seed([target, untouched], cached: [
                target.id: CachedChannelData().withUpdatedAbout("Keep this").withUpdatedBoostsToUnrestrict(5).withUpdatedAppliedBoosts(8),
                untouched.id: CachedChannelData().withUpdatedAppliedBoosts(3)
            ], in: account)
            let peers = TelegramEngine(account: account).peers
            let rows = [
                myBoost(slot: 7, peer: channelPeer(41), date: 71, expires: 85),
                myBoost(slot: 1, peer: channelPeer(42), date: 72, expires: 86, cooldown: 80),
                myBoost(slot: 2, peer: channelPeer(41), date: 73, expires: 87),
                myBoost(slot: 4, peer: channelPeer(99), date: 74, expires: 88),
                myBoost(slot: 3, date: 75, expires: 89)
            ]
            script.enqueue(applyMethod, [.value(myBoosts(rows, chats: [channelWire(42, title: "Also boosted")])),
                .error("BOOSTS_EMPTY"), .value(myBoosts([]))])
            let stored = try XCTUnwrap(first(peers.applyChannelBoost(peerId: target.id, slots: [7, 2, 7])))
            XCTAssertEqual(stored.boosts.map(\.slot), [7, 1, 2, 4, 3])
            XCTAssertEqual(stored.boosts.map { $0.peer?.id }, [target.id, channelId(42), target.id, nil, nil])
            let current = try channelCache(target.id, in: account)
            XCTAssertEqual(current?.appliedBoosts, 2)
            XCTAssertEqual(current?.boostsToUnrestrict, 5)
            XCTAssertEqual(current?.about, "Keep this")
            XCTAssertEqual(try channelCache(channelId(42), in: account)?.appliedBoosts, 1)
            XCTAssertEqual(try channelCache(untouched.id, in: account)?.appliedBoosts, 3)
            XCTAssertNil(try channelCache(channelId(99), in: account))
            let count = Atomic<Int>(value: 0)
            let invalid = peers.applyChannelBoost(peerId: channelId(999), slots: [1])
            let refused = peers.applyChannelBoost(peerId: target.id, slots: [1])
            for request in [invalid, refused] {
                XCTAssertTrue(try terminal(request |> beforeNext { _ in _ = count.modify { $0 + 1 } }))
            }
            XCTAssertEqual(count.with { $0 }, 0)
            XCTAssertEqual(try first(peers.applyChannelBoost(peerId: target.id, slots: []))?.boosts, [])
            XCTAssertEqual(try channelCache(target.id, in: account)?.appliedBoosts, 2)
            XCTAssertEqual(try channelCache(channelId(42), in: account)?.appliedBoosts, 1)
            let input = inputChannel(41)
            XCTAssertEqual(script.payloads(applyMethod), [
                wireWords(0x6b7da746, 1) + wireVector([wireWords(7), wireWords(2), wireWords(7)]) + input,
                wireWords(0x6b7da746, 1) + wireVector([wireWords(1)]) + input,
                wireWords(0x6b7da746, 0) + input
            ])
        }
    }

    func testBoostersPageWithServerOffsetsAndRetainsLoadedRowsAfterError() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(51)
            try seed([channel, fixtureUser(52)], in: account)
            let attachments = wireLong(53) + wireWords(301, 100, 200)
            let extra = tlText("premium-gift") + wireWords(3) + wireLong(9_007_199_254_740_993)
            let full = wireWords(0x4b3e14d6, 127) + tlText("gift-1") + attachments + extra
            let anonymous = wireWords(0x4b3e14d6, 8) + tlText("anonymous") + wireWords(101, 201)
            let missing = wireWords(0x4b3e14d6, 33) + tlText("missing-user") + wireLong(99) + wireWords(102, 202, 8)
            let storedUser = wireWords(0x4b3e14d6, 1) + tlText("stored-user") + wireLong(52) + wireWords(103, 203)
            script.enqueue(listMethod, [
                .value(boostPage(count: 10, boosts: [full, anonymous], offset: "second", users: [userWire(53, name: "New booster")])),
                .value(boostPage(count: 5, boosts: [missing, storedUser], offset: "third")),
                .error("CHANNEL_PRIVATE")
            ])
            let context = ChannelBoostersContext(account: account, peerId: channel.id, gift: false)
            let firstPage = try loaded(context, ids: ["gift-1", "anonymous"], canLoadMore: true)
            XCTAssertTrue(firstPage.hasLoadedOnce)
            XCTAssertEqual(firstPage.count, 10)
            let gift = try XCTUnwrap(firstPage.boosts.first)
            XCTAssertEqual(gift.flags, [.isGift, .isGiveaway, .isUnclaimed])
            XCTAssertEqual(gift.peer?.id, PeerId(53))
            XCTAssertEqual(gift.date, 100)
            XCTAssertEqual(gift.expires, 200)
            XCTAssertEqual(gift.multiplier, 3)
            XCTAssertEqual(gift.stars, 9_007_199_254_740_993)
            XCTAssertEqual(gift.slug, "premium-gift")
            XCTAssertEqual(gift.giveawayMessageId, MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 301))
            let noPeer = try XCTUnwrap(firstPage.boosts.last)
            XCTAssertEqual(noPeer.flags, [.isUnclaimed])
            XCTAssertEqual(noPeer.multiplier, 1)
            XCTAssertNil(noPeer.peer)
            XCTAssertNil(noPeer.giveawayMessageId)
            XCTAssertNil(noPeer.stars)
            XCTAssertNil(noPeer.slug)
            let cache = try XCTUnwrap(readBoostCache(channel.id, in: account))
            XCTAssertEqual(cache, BoosterCacheFixture(boosts: [
                .init(flags: 7, id: "gift-1", peerId: PeerId(53).toInt64(), date: 100, expires: 200, multiplier: 3,
                    stars: 9_007_199_254_740_993, slug: "premium-gift", channelPeerId: channel.id.toInt64(), giveawayMessageId: 301),
                .init(flags: 4, id: "anonymous", peerId: nil, date: 101, expires: 201, multiplier: 1,
                    stars: nil, slug: nil, channelPeerId: channel.id.toInt64(), giveawayMessageId: nil)
            ], count: 10))
            let user = try first(account.postbox.transaction { $0.getPeer(PeerId(53)) as? TelegramUser })
            XCTAssertEqual(user?.firstName, "New booster")

            context.loadMore()
            let next = try loaded(context, ids: ["gift-1", "anonymous", "missing-user", "stored-user"], canLoadMore: true)
            XCTAssertEqual(next.count, 13)
            XCTAssertEqual(next.boosts.map(\.multiplier), [3, 1, 8, 1])
            XCTAssertEqual(next.boosts.map { $0.peer?.id }, [PeerId(53), nil, nil, PeerId(52)])
            context.loadMore()
            let ended = try loaded(context, ids: ["gift-1", "anonymous", "missing-user", "stored-user"], canLoadMore: false)
            XCTAssertEqual(ended.boosts, next.boosts)
            XCTAssertEqual(ended.count, 13)
            context.loadMore()
            XCTAssertEqual(try readBoostCache(channel.id, in: account), cache)
            XCTAssertEqual(script.payloads(listMethod), [
                listRequest(51, offset: "", limit: 25),
                listRequest(51, offset: "second", limit: 50),
                listRequest(51, offset: "third", limit: 50)
            ])
        }
    }

    func testWarmCacheRestoresBoostFieldsAndGiftQuerySkipsSharedCache() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(61)
            let known = fixtureUser(62)
            try seed([channel, known], in: account)
            let cache = BoosterCacheFixture(boosts: [
                .init(flags: 0x405, id: "cached", peerId: known.id.toInt64(), date: 31, expires: 91, multiplier: 4,
                      stars: 650, slug: "stored-slug", channelPeerId: channel.id.toInt64(), giveawayMessageId: 42),
                .init(flags: 0, id: "unknown", peerId: PeerId(999).toInt64(), date: 32, expires: 92, multiplier: 1,
                      stars: nil, slug: nil, channelPeerId: channel.id.toInt64(), giveawayMessageId: nil)
            ], count: 15)
            let entry = try XCTUnwrap(CodableEntry(cache))
            let cacheKey = boostCacheId(channel.id)
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: cacheKey, entry: entry) })
            let ordinary = ChannelBoostersContext(account: account, peerId: channel.id, gift: false)
            let warm = try first(ordinary.state |> filter { $0.isLoadingMore && $0.hasLoadedOnce })
            XCTAssertEqual(warm.boosts.map(\.id), ["cached", "unknown"])
            XCTAssertEqual(warm.count, 15)
            XCTAssertTrue(warm.canLoadMore)
            let restored = try XCTUnwrap(warm.boosts.first)
            XCTAssertEqual(restored.peer?.id, known.id)
            XCTAssertEqual(restored.flags.rawValue, 0x405)
            XCTAssertEqual(restored.date, 31)
            XCTAssertEqual(restored.expires, 91)
            XCTAssertEqual(restored.multiplier, 4)
            XCTAssertEqual(restored.stars, 650)
            XCTAssertEqual(restored.slug, "stored-slug")
            XCTAssertEqual(restored.giveawayMessageId, MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 42))
            XCTAssertNil(warm.boosts.last?.peer)
            let ordinaryIssued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in script.payloads(self.listMethod).count == 1 }, object: nil)
            wait(for: [ordinaryIssued], timeout: 5)

            let gifted = ChannelBoostersContext(account: account, peerId: channel.id, gift: true)
            let cold = try first(gifted.state |> filter(\.isLoadingMore))
            XCTAssertFalse(cold.hasLoadedOnce)
            XCTAssertTrue(cold.boosts.isEmpty)
            XCTAssertEqual(cold.count, 0)
            let giftIssued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in script.payloads(self.listMethod).count == 2 }, object: nil)
            wait(for: [giftIssued], timeout: 5)
            XCTAssertEqual(try readBoostCache(channel.id, in: account), cache)
            XCTAssertEqual(script.payloads(listMethod), [
                listRequest(61, offset: "", limit: 25), listRequest(61, offset: "", limit: 25, gift: true)
            ])
        }
    }

    func testReloadReplacesGiftRowsAtCurrentOffsetAndWritesTheReturnedPage() throws {
        try withAccount { account, script in
            let channel = fixtureChannel(71)
            try seed([channel], in: account)
            let old = wireWords(0x4b3e14d6, 34) + tlText("before") + wireWords(30, 40, 4)
            let replacement = wireWords(0x4b3e14d6, 34) + tlText("replacement") + wireWords(31, 41, 2)
            let last = wireWords(0x4b3e14d6, 2) + tlText("last") + wireWords(32, 42)
            script.enqueue(listMethod, [
                .value(boostPage(count: 8, boosts: [old], offset: "resume")),
                .value(boostPage(count: 7, boosts: [replacement], offset: "after")),
                .value(boostPage(count: 100, boosts: [last]))
            ])
            let context = ChannelBoostersContext(account: account, peerId: channel.id, gift: true)
            XCTAssertEqual(try loaded(context, ids: ["before"], canLoadMore: true).count, 8)
            XCTAssertEqual(try readBoostCache(channel.id, in: account)?.boosts.map(\.id), ["before"])
            context.reload()
            let reloaded = try loaded(context, ids: ["replacement"], canLoadMore: true)
            XCTAssertEqual(reloaded.count, 7)
            XCTAssertEqual(reloaded.boosts.first?.flags, [.isGift])
            XCTAssertEqual(try readBoostCache(channel.id, in: account)?.boosts.map(\.id), ["replacement"])
            context.loadMore()
            let final = try loaded(context, ids: ["replacement", "last"], canLoadMore: false)
            XCTAssertEqual(final.count, 3)
            XCTAssertEqual(try readBoostCache(channel.id, in: account)?.boosts.map(\.id), ["replacement"])
            XCTAssertEqual(try readBoostCache(channel.id, in: account)?.count, 7)
            let missing = ChannelBoostersContext(account: account, peerId: channelId(999), gift: false)
            let empty = try loaded(missing, ids: [], canLoadMore: false)
            XCTAssertEqual(empty, .Empty)
            XCTAssertEqual(script.payloads(listMethod), [
                listRequest(71, offset: "", limit: 25, gift: true),
                listRequest(71, offset: "resume", limit: 50, gift: true),
                listRequest(71, offset: "after", limit: 50, gift: true)
            ])
        }
    }

    private func loaded(_ context: ChannelBoostersContext, ids: [String], canLoadMore: Bool) throws -> ChannelBoostersContext.State {
        try first(context.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore && $0.canLoadMore == canLoadMore && $0.boosts.map(\.id) == ids })
    }

    private func boostCacheId(_ id: PeerId) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: id.toInt64())
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedChannelBoosts, key: key)
    }

    private func readBoostCache(_ id: PeerId, in account: Account) throws -> BoosterCacheFixture? {
        let key = boostCacheId(id)
        return try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(BoosterCacheFixture.self) })
    }

    private func listRequest(_ id: Int64, offset: String, limit: UInt32, gift: Bool = false) -> Data {
        wireWords(0x60f67660, gift ? 1 : 0) + inputChannel(id) + tlText(offset) + wireWords(limit)
    }

    private func boostPage(count: UInt32, boosts: [Data], offset: String? = nil, users: [Data] = []) -> Data {
        wireWords(0x86f8613c, offset == nil ? 0 : 1, count) + wireVector(boosts) + (offset.map(tlText) ?? Data()) + wireVector(users)
    }

    private func fixtureChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(
            id: channelId(id), accessHash: .personal(id + 1000), title: "Channel \(id)", username: nil, photo: [],
            creationDate: 50, version: 0, participationStatus: .member, info: .group(.init(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func seed(_ peers: [Peer], cached: [PeerId: CachedPeerData] = [:], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
        })
    }

    private func channelCache(_ peerId: PeerId, in account: Account) throws -> CachedChannelData? {
        try first(account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) as? CachedChannelData })
    }

    private func inputChannel(_ id: Int64) -> Data {
        wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 1000)
    }

    private func channelPeer(_ id: Int64) -> Data {
        wireWords(0xa2a5371e) + wireLong(id)
    }

    private func userPeer(_ id: Int64) -> Data {
        wireWords(0x59511722) + wireLong(id)
    }

    private func channelWire(_ id: Int64, title: String) -> Data {
        wireWords(0x7ad15240, 0x2100, 0) + wireLong(id) + wireLong(id + 1000) + tlText(title) + wireWords(0x37c1011c, 50)
    }

    private func userWire(_ id: Int64, name: String) -> Data {
        wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + tlText(name)
    }

    private func myBoost(slot: UInt32, peer: Data? = nil, date: UInt32, expires: UInt32, cooldown: UInt32? = nil) -> Data {
        let flags: UInt32 = (peer == nil ? 0 : 1) + (cooldown == nil ? 0 : 2)
        return wireWords(0xc448415c, flags, slot) + (peer ?? Data()) + wireWords(date, expires)
            + (cooldown.map { wireWords($0) } ?? Data())
    }

    private func myBoosts(_ rows: [Data], chats: [Data] = [], users: [Data] = []) -> Data {
        wireWords(0x9ae228e2) + wireVector(rows) + wireVector(chats) + wireVector(users)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
    }
}
