import Postbox
import XCTest
@testable import TelegramCore

final class BoostContracts: XCTestCase {
    private typealias Booster = ChannelBoostersContext.State.Boost
    private typealias BoosterState = ChannelBoostersContext.State

    private let premium = PrepaidGiveaway(id: 9_007_199_254_740_993, prize: .premium(months: 6), quantity: 5, date: 120)
    private let stars = PrepaidGiveaway(id: 9_007_199_254_740_994, prize: .stars(stars: 9_007_199_254_740_995, boosts: 12), quantity: 3, date: 125)

    private func status(
        level: Int = 2, boosts: Int = 19, giftBoosts: Int? = 7, currentLevel: Int = 12, nextLevel: Int? = 25,
        audience: StatsPercentValue? = StatsPercentValue(value: 13.5, total: 90),
        url: String = "https://t.me/boost/example", giveaways: [PrepaidGiveaway]? = nil, boostedByMe: Bool = true
    ) -> ChannelBoostStatus {
        return ChannelBoostStatus(
            level: level, boosts: boosts, giftBoosts: giftBoosts, currentLevelBoosts: currentLevel,
            nextLevelBoosts: nextLevel, premiumAudience: audience, url: url,
            prepaidGiveaways: giveaways ?? [premium, stars], boostedByMe: boostedByMe
        )
    }

    func testChannelStatusEqualityDependsOnEachThresholdAndDisplayField() {
        let reference = status()
        let alternatives: [(String, ChannelBoostStatus)] = [
            ("level", status(level: 3)),
            ("boosts", status(boosts: 20)),
            ("gift count", status(giftBoosts: 0)),
            ("gift count absent", status(giftBoosts: nil)),
            ("current level threshold", status(currentLevel: 13)),
            ("next level threshold", status(nextLevel: 26)),
            ("next level absent", status(nextLevel: nil)),
            ("audience amount", status(audience: StatsPercentValue(value: 13, total: 90))),
            ("audience total", status(audience: StatsPercentValue(value: 13.5, total: 91))),
            ("audience absent", status(audience: nil)),
            ("URL", status(url: "https://t.me/boost/other")),
            ("giveaways", status(giveaways: [premium])),
            ("giveaway order", status(giveaways: [stars, premium])),
            ("my boost", status(boostedByMe: false))
        ]

        for (field, changed) in alternatives {
            XCTAssertNotEqual(reference, changed, field)
            XCTAssertNotEqual(changed, reference, field)
        }
        XCTAssertEqual(reference, status())
    }

    func testReplacingBoostCountDoesNotRecalculateStatusOrDropGiveaways() {
        let original = status()
        let raised = original.withUpdated(boosts: 26)
        let cleared = raised.withUpdated(boosts: 0)

        XCTAssertEqual(original.boosts, 19)
        XCTAssertEqual(raised.boosts, 26)
        XCTAssertEqual(cleared.boosts, 0)
        for snapshot in [raised, cleared] {
            XCTAssertEqual(snapshot.level, 2)
            XCTAssertEqual(snapshot.currentLevelBoosts, 12)
            XCTAssertEqual(snapshot.nextLevelBoosts, 25)
            XCTAssertEqual(snapshot.giftBoosts, 7)
            XCTAssertEqual(snapshot.premiumAudience?.value, 13.5)
            XCTAssertEqual(snapshot.premiumAudience?.total, 90)
            XCTAssertEqual(snapshot.url, "https://t.me/boost/example")
            XCTAssertTrue(snapshot.boostedByMe)
            XCTAssertEqual(snapshot.prepaidGiveaways.map(\.id), [9_007_199_254_740_993, 9_007_199_254_740_994])
            XCTAssertEqual(snapshot.prepaidGiveaways.map(\.prize), [.premium(months: 6), .stars(stars: 9_007_199_254_740_995, boosts: 12)])
            XCTAssertEqual(snapshot.prepaidGiveaways.map(\.quantity), [5, 3])
            XCTAssertEqual(snapshot.prepaidGiveaways.map(\.date), [120, 125])
        }
        XCTAssertEqual(original.withUpdated(boosts: 19), original)
        let maximumLevel = status(giftBoosts: nil, nextLevel: nil, audience: nil, giveaways: [], boostedByMe: false)
            .withUpdated(boosts: Int.max)
        XCTAssertEqual(maximumLevel.boosts, Int.max)
        XCTAssertNil(maximumLevel.giftBoosts)
        XCTAssertNil(maximumLevel.nextLevelBoosts)
        XCTAssertNil(maximumLevel.premiumAudience)
        XCTAssertTrue(maximumLevel.prepaidGiveaways.isEmpty)
        XCTAssertFalse(maximumLevel.boostedByMe)
    }

    func testMyBoostStatusPreservesSlotOrderAssignmentDatesAndCooldown() {
        let assigned = MyBoostStatus.Boost(slot: 9, peer: user(42), date: 1_700_000_001, expires: Int32.max, cooldownUntil: 1_700_000_601)
        let unassigned = MyBoostStatus.Boost(slot: 3, peer: nil, date: 1_700_000_003, expires: 1_700_001_003, cooldownUntil: nil)
        let result = MyBoostStatus(boosts: [assigned, unassigned])

        XCTAssertEqual(result.boosts.map(\.slot), [9, 3])
        XCTAssertEqual(result.boosts.map { $0.peer?.id }, [PeerId(42), nil])
        XCTAssertEqual(result.boosts.map(\.date), [1_700_000_001, 1_700_000_003])
        XCTAssertEqual(result.boosts.map(\.expires), [Int32.max, 1_700_001_003])
        XCTAssertEqual(result.boosts.map(\.cooldownUntil), [1_700_000_601, nil])
        XCTAssertNotEqual(result, MyBoostStatus(boosts: [unassigned, assigned]))
        XCTAssertNotEqual(result, MyBoostStatus(boosts: [assigned]))
        XCTAssertEqual(result, MyBoostStatus(boosts: [assigned, unassigned]))

        let fields = [
            MyBoostStatus.Boost(slot: 10, peer: user(42), date: 1_700_000_001, expires: Int32.max, cooldownUntil: 1_700_000_601),
            MyBoostStatus.Boost(slot: 9, peer: nil, date: 1_700_000_001, expires: Int32.max, cooldownUntil: 1_700_000_601),
            MyBoostStatus.Boost(slot: 9, peer: user(42), date: 1_700_000_002, expires: Int32.max, cooldownUntil: 1_700_000_601),
            MyBoostStatus.Boost(slot: 9, peer: user(42), date: 1_700_000_001, expires: Int32.max - 1, cooldownUntil: 1_700_000_601),
            MyBoostStatus.Boost(slot: 9, peer: user(42), date: 1_700_000_001, expires: Int32.max, cooldownUntil: nil)
        ]
        for changed in fields {
            XCTAssertNotEqual(assigned, changed)
        }
    }

    func testBoosterFlagsAreIndependentAndKeepUnrecognizedBits() {
        XCTAssertEqual(Booster.Flags.isGift.rawValue, 1)
        XCTAssertEqual(Booster.Flags.isGiveaway.rawValue, 2)
        XCTAssertEqual(Booster.Flags.isUnclaimed.rawValue, 4)

        var flags = Booster.Flags(rawValue: 0x405)
        XCTAssertTrue(flags.contains(.isGift))
        XCTAssertFalse(flags.contains(.isGiveaway))
        XCTAssertTrue(flags.contains(.isUnclaimed))
        flags.insert(.isGiveaway)
        flags.remove(.isGift)
        XCTAssertEqual(flags.rawValue, 0x406)
        XCTAssertEqual(flags.intersection([.isGift, .isGiveaway, .isUnclaimed]), [.isGiveaway, .isUnclaimed])
    }

    func testBoosterEqualityDistinguishesEveryOptionalPayloadAndTimestamp() {
        let original = booster()
        let changes: [(String, (inout Booster) -> Void)] = [
            ("flags", { $0.flags = [.isGiveaway] }),
            ("opaque ID", { $0.id = "boost-other" }),
            ("peer", { $0.peer = nil }),
            ("date", { $0.date = 301 }),
            ("expires", { $0.expires = 901 }),
            ("multiplier", { $0.multiplier = 1 }),
            ("stars", { $0.stars = 9_007_199_254_740_994 }),
            ("stars absent", { $0.stars = nil }),
            ("slug", { $0.slug = nil }),
            ("giveaway message", { $0.giveawayMessageId = nil })
        ]

        XCTAssertEqual(original.giveawayMessageId?.peerId, PeerId(8_589_934_601))
        XCTAssertEqual(original.giveawayMessageId?.id, 51)
        XCTAssertEqual(original.stars, 9_007_199_254_740_993)
        XCTAssertEqual(original, booster())
        for (field, change) in changes {
            var modified = original
            change(&modified)
            XCTAssertNotEqual(original, modified, field)
        }
    }

    func testBoosterListDistinguishesInitialLoadingFromLoadedEmptyAndKeepsResultOrder() {
        let empty = BoosterState.Empty
        let loading = BoosterState.Loading
        XCTAssertTrue(empty.hasLoadedOnce)
        XCTAssertFalse(loading.hasLoadedOnce)
        XCTAssertNotEqual(empty, loading)
        for snapshot in [empty, loading] {
            XCTAssertTrue(snapshot.boosts.isEmpty)
            XCTAssertFalse(snapshot.isLoadingMore)
            XCTAssertFalse(snapshot.canLoadMore)
            XCTAssertEqual(snapshot.count, 0)
        }

        let first = booster()
        var second = first
        second.id = "boost-second"
        second.peer = nil
        let populated = BoosterState(boosts: [first, second], isLoadingMore: true, hasLoadedOnce: true, canLoadMore: true, count: 23)
        XCTAssertEqual(populated.boosts.map(\.id), ["boost-first", "boost-second"])
        XCTAssertEqual(populated.boosts.map { $0.peer?.id }, [PeerId(42), nil])
        XCTAssertEqual(populated.count, 23)
        let changes: [(String, (inout BoosterState) -> Void)] = [
            ("order", { $0.boosts.reverse() }),
            ("loading more", { $0.isLoadingMore = false }),
            ("loaded once", { $0.hasLoadedOnce = false }),
            ("pagination", { $0.canLoadMore = false }),
            ("count", { $0.count = 22 })
        ]
        for (field, change) in changes {
            var state = populated
            change(&state)
            XCTAssertNotEqual(state, populated, field)
        }
    }

    private func booster() -> Booster {
        return Booster(
            flags: [.isGift, .isUnclaimed], id: "boost-first", peer: user(42), date: 300, expires: 900,
            multiplier: 4, stars: 9_007_199_254_740_993, slug: "spring",
            giveawayMessageId: MessageId(peerId: PeerId(8_589_934_601), namespace: Namespaces.Message.Cloud, id: 51)
        )
    }

    private func user(_ id: Int64) -> EnginePeer {
        return .user(TelegramUser(
            id: PeerId(id), accessHash: nil, firstName: "Booster", lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
            verificationIconFileId: nil
        ))
    }
}
