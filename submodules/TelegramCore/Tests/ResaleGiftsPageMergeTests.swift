import Foundation
import XCTest
@testable import TelegramCore

/// #461: the market's grid shows one cell per slug, and a page that repeated lots already listed left their first slots
/// blank and made them jump to the later ones while scrolling.
final class ResaleGiftsPageMergeTests: XCTestCase {
    private func lot(_ number: Int32, stars: Int64 = 100) -> StarGift {
        return .unique(StarGift.UniqueGift(id: Int64(number), giftId: 2, title: "Cake", number: number, slug: "Cake-\(number)",
            owner: nil, attributes: [], availability: .init(issued: 1, total: 100), giftAddress: nil,
            resellAmounts: [CurrencyAmount(amount: StarsAmount(value: stars, nanos: 0), currency: .stars)], resellForTonOnly: false,
            releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil,
            hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
    }

    private func numbers(_ gifts: [StarGift]) -> [Int32] {
        return gifts.map { gift in
            if case let .unique(uniqueGift) = gift {
                return uniqueGift.number
            }
            return -1
        }
    }

    private func stars(_ gift: StarGift) -> Int64? {
        if case let .unique(uniqueGift) = gift {
            return uniqueGift.resellAmounts?.first?.amount.value
        }
        return nil
    }

    func testNewLotsAreAppendedInServerOrder() {
        var gifts = [lot(1), lot(2), lot(3)]
        let added = mergeResaleGiftsPage([lot(4), lot(5)], into: &gifts)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(numbers(gifts), [1, 2, 3, 4, 5])
    }

    /// The video's list: a page that starts with the last page's lots again.
    func testRepeatedLotsKeepTheirPlaceAndAreNotListedTwice() {
        var gifts = [lot(10), lot(11), lot(12), lot(13), lot(14)]
        let added = mergeResaleGiftsPage([lot(13), lot(14), lot(15), lot(12), lot(16)], into: &gifts)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(numbers(gifts), [10, 11, 12, 13, 14, 15, 16])
    }

    func testRepeatedLotTakesTheNewerCopy() {
        var gifts = [lot(1, stars: 100), lot(2, stars: 200)]
        let added = mergeResaleGiftsPage([lot(1, stars: 150), lot(3)], into: &gifts)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(numbers(gifts), [1, 2, 3])
        XCTAssertEqual(stars(gifts[0]), 150)
    }

    func testPageOfRepeatsOnlyAddsNothing() {
        var gifts = [lot(1), lot(2)]
        let added = mergeResaleGiftsPage([lot(2), lot(1)], into: &gifts)
        XCTAssertEqual(added, 0)
        XCTAssertEqual(numbers(gifts), [1, 2])
    }

    func testRepeatWithinOnePageIsListedOnce() {
        var gifts: [StarGift] = []
        let added = mergeResaleGiftsPage([lot(1), lot(2), lot(1, stars: 300), lot(3)], into: &gifts)
        XCTAssertEqual(added, 3)
        XCTAssertEqual(numbers(gifts), [1, 2, 3])
        XCTAssertEqual(stars(gifts[0]), 300)
    }
}
