import Foundation
import XCTest
@testable import TelegramCore

/// Layer 240 gave the bit of `payments.getSavedStarGifts` that asked for gifts on sale for TON to another field, so the
/// client asks for unique gifts and keeps the listed ones itself, page by page.
final class ProfileGiftsOnSaleTests: XCTestCase {
    private func gift(_ number: Int32, ton: Int64?) -> ProfileGiftsContext.State.StarGift {
        let unique = StarGift.UniqueGift(id: Int64(number), giftId: 2, title: "Cake", number: number, slug: "Cake-\(number)",
            owner: nil, attributes: [], availability: .init(issued: 1, total: 100), giftAddress: nil,
            resellAmounts: ton.map { [CurrencyAmount(amount: StarsAmount(value: $0, nanos: 0), currency: .ton)] },
            resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil,
            flags: ton == nil ? [] : [.isOnchainSale], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil,
            craftChancePermille: nil)
        return ProfileGiftsContext.State.StarGift(gift: .unique(unique), reference: nil, fromPeer: nil, date: number, text: nil,
            entities: nil, nameHidden: false, savedToProfile: true, pinnedToTop: false, convertStars: nil, canUpgrade: false,
            canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil, canResaleDate: nil,
            collectionIds: nil, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil, number: nil,
            isRefunded: false, canCraftAt: nil)
    }

    func testTheRequestAsksForUniqueGiftsWithoutTheReusedBits() {
        var filter = ProfileGiftsContext.Filters.All
        filter.insert(.onTonSale)
        let flags = savedStarGiftsRequestFlags(filter: filter, sorting: .date, hasCollection: false)
        XCTAssertEqual(flags & (1 << 11 | 1 << 12), 0)
        // unlimited, upgradable and not upgradable are left out; unique, displayed and hidden are not.
        XCTAssertEqual(flags, 1 << 2 | 1 << 7 | 1 << 8)
    }

    func testOtherFiltersAskWhatTheyAskedBefore() {
        XCTAssertEqual(savedStarGiftsRequestFlags(filter: .All, sorting: .date, hasCollection: false), 0)
        XCTAssertEqual(savedStarGiftsRequestFlags(filter: .All, sorting: .value, hasCollection: true), 1 << 5 | 1 << 6)
        XCTAssertEqual(savedStarGiftsRequestFlags(filter: [.unique, .displayed], sorting: .date, hasCollection: false), 1 << 0 | 1 << 2 | 1 << 7 | 1 << 8)
        XCTAssertEqual(savedStarGiftsRequestFlags(filter: .peerColor, sorting: .date, hasCollection: false), 1 << 9)
    }

    func testAPageKeepsOnlyListedGiftsAndLeavesTheRestToLoad() {
        let page = savedStarGiftsOnSalePage([gift(1, ton: 5), gift(2, ton: nil), gift(3, ton: nil)], loadedBefore: 0, serverCount: 10, nextOffset: "a")
        XCTAssertEqual(page.gifts.map(\.date), [1])
        XCTAssertEqual(page.count, 8)
        XCTAssertFalse(page.continuesAtOnce)
    }

    func testAPageWithNothingListedContinuesAtOnce() {
        let page = savedStarGiftsOnSalePage([gift(2, ton: nil)], loadedBefore: 3, serverCount: 10, nextOffset: "a")
        XCTAssertTrue(page.gifts.isEmpty)
        XCTAssertTrue(page.continuesAtOnce)
    }

    func testTheLastPageCountsWhatIsListed() {
        let page = savedStarGiftsOnSalePage([gift(2, ton: nil), gift(4, ton: 1)], loadedBefore: 3, serverCount: 10, nextOffset: nil)
        XCTAssertEqual(page.count, 4)
        XCTAssertFalse(page.continuesAtOnce)
        XCTAssertFalse(savedStarGiftsOnSalePage([gift(2, ton: nil)], loadedBefore: 0, serverCount: 1, nextOffset: nil).continuesAtOnce)
    }
}
