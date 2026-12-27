import XCTest
import Postbox
@testable import TelegramCore

final class AmountModelTests: XCTestCase {
    func testFractionalCarryAcrossNegativeWholeUnits() {
        let balance = StarsAmount(value: -3, nanos: 900_000_000)
        let credit = StarsAmount(value: 1, nanos: 200_000_000)

        let credited = balance + credit
        let restored = credited - credit

        XCTAssertEqual(credited.value, -1)
        XCTAssertEqual(credited.nanos, 100_000_000)
        XCTAssertEqual(credited.totalValue, -0.9)
        XCTAssertEqual(credited.description, "-0.90")
        XCTAssertEqual(restored.value, -3)
        XCTAssertEqual(restored.nanos, 900_000_000)
    }

    func testFormattingUsesTheTotalWithoutNormalizingStoredFields() {
        let exactWhole = StarsAmount(value: 1, nanos: 1_000_000_000)
        let negativeDust = StarsAmount(value: -1, nanos: 999_999_999)

        XCTAssertEqual(exactWhole.stringValue, "2")
        XCTAssertEqual(exactWhole.value, 1)
        XCTAssertEqual(exactWhole.nanos, 1_000_000_000)
        XCTAssertEqual(negativeDust.stringValue, "-0.00")
        XCTAssertLessThan(negativeDust, .zero)
    }

    func testAmountJSONPreservesIntegerWidthsAndRejectsInvalidFields() throws {
        let amount = try decode(StarsAmount.self, #"{"value":-9223372036854775808,"nanos":2147483647,"version":2}"#)

        XCTAssertEqual(amount.value, Int64.min)
        XCTAssertEqual(amount.nanos, Int32.max)
        XCTAssertThrowsError(try decode(StarsAmount.self, #"{"value":1}"#))
        XCTAssertThrowsError(try decode(StarsAmount.self, #"{"value":1,"nanos":2147483648}"#))
        XCTAssertThrowsError(try decode(StarsAmount.self, #"{"value":"1","nanos":0}"#))
    }

    func testAPIAmountConstructorsPreserveCurrencyAndFractionalFields() {
        let stars = CurrencyAmount(apiAmount: .starsAmount(.init(amount: 9_007_199_254_740_993, nanos: 56)))
        let ton = CurrencyAmount(apiAmount: .starsTonAmount(.init(amount: Int64.min)))
        let bareStars = StarsAmount(apiAmount: .starsAmount(.init(amount: -7, nanos: 900_000_001)))
        let bareTon = StarsAmount(apiAmount: .starsTonAmount(.init(amount: 5)))

        XCTAssertEqual(stars.currency, .stars)
        XCTAssertEqual(ton.currency, .ton)
        XCTAssertEqual(ton.amount.nanos, 0)
        XCTAssertEqual(bareStars.value, -7)
        XCTAssertEqual(bareStars.nanos, 900_000_001)
        XCTAssertEqual(bareTon.value, 5)
        XCTAssertEqual(bareTon.nanos, 0)
        guard case let .starsAmount(starsData) = stars.apiAmount, case let .starsTonAmount(tonData) = ton.apiAmount else {
            return XCTFail("Unexpected outgoing currency constructor")
        }
        XCTAssertEqual(starsData.amount, 9_007_199_254_740_993)
        XCTAssertEqual(starsData.nanos, 56)
        XCTAssertEqual(tonData.amount, Int64.min)
    }

    func testUnknownCurrencyDecodesAsStarsAndWritesCanonicalCurrencyCode() throws {
        let amount = try decode(CurrencyAmount.self, #"{"a":{"value":9223372036854775807,"nanos":-24},"c":72}"#)
        let encoded = try jsonObject(amount)
        let fields = try XCTUnwrap(encoded["a"] as? [String: Any])

        XCTAssertEqual(amount.currency, .stars)
        XCTAssertEqual(amount.amount.value, Int64.max)
        XCTAssertEqual(amount.amount.nanos, -24)
        XCTAssertEqual(Set(encoded.keys), ["a", "c"])
        XCTAssertEqual((encoded["c"] as? NSNumber)?.int32Value, 0)
        XCTAssertEqual((fields["value"] as? NSNumber)?.int64Value, Int64.max)
        XCTAssertEqual((fields["nanos"] as? NSNumber)?.int32Value, -24)
    }

    func testPaidStarsAttributeStoresExactAmountAndDecodesOlderRecords() throws {
        let legacyEncoder = PostboxEncoder()
        legacyEncoder.encodeBool(true, forKey: "ps")
        let oldRecord = PaidStarsMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: legacyEncoder.makeData())))
        XCTAssertEqual(oldRecord.stars.value, 0)
        XCTAssertEqual(oldRecord.stars.nanos, 0)
        XCTAssertTrue(oldRecord.postponeSending)

        let fresh = PaidStarsMessageAttribute(stars: StarsAmount(value: Int64.max, nanos: -42), postponeSending: false)
        let encoder = PostboxEncoder()
        fresh.encode(encoder)
        let buffer = MemoryBuffer(data: encoder.makeData())
        let fields = PostboxDecoder(buffer: buffer)
        let storedAmount = try XCTUnwrap(fields.decodeCodable(StarsAmount.self, forKey: "s"))
        let decoded = PaidStarsMessageAttribute(decoder: PostboxDecoder(buffer: buffer))

        XCTAssertEqual(storedAmount.value, Int64.max)
        XCTAssertEqual(storedAmount.nanos, -42)
        XCTAssertFalse(fields.decodeBoolForKey("ps", orElse: true))
        XCTAssertEqual(decoded, fresh)
    }

    func testGiveawayConstructionNormalizesNewProductIdsAndPreservesCachedIds() throws {
        let legacy = try decode(StarsGiveawayOption.self, #"{"count":9007199254740993,"yearlyBoosts":4,"currency":"USD","amount":199,"storeProductId":"telegram_stars.topup.25","winners":[{"users":3,"starsPerUser":3002399751580331}]}"#)
        let fresh = StarsGiveawayOption(count: 25, yearlyBoosts: 4, storeProductId: "telegram_stars.topup.25", currency: "USD", amount: 199, winners: [], isExtended: true, isDefault: false)

        XCTAssertEqual(legacy.count, 9_007_199_254_740_993)
        XCTAssertEqual(legacy.storeProductId, "telegram_stars.topup.25")
        XCTAssertEqual(legacy.winners, [.init(users: 3, starsPerUser: 3_002_399_751_580_331, isDefault: false)])
        XCTAssertFalse(legacy.isExtended)
        XCTAssertFalse(legacy.isDefault)
        XCTAssertEqual(fresh.storeProductId, "org.telegram.telegramStars.topup.25")
        XCTAssertTrue(fresh.isExtended)
        XCTAssertTrue(fresh.winners.isEmpty)
    }

    func testRevenueBalancesPreferLegacyStarsAndWriteModernKeys() throws {
        let balances = try decode(StarsRevenueStats.Balances.self, """
        {
          "currentBalanceStars":{"value":7,"nanos":300000000},
          "currentBalance":{"a":{"value":20,"nanos":0},"c":1},
          "availableBalance":{"a":{"value":12,"nanos":0},"c":1},
          "overallRevenueStars":{"value":9007199254740993,"nanos":0},
          "withdrawEnabled":true,
          "nextWithdrawalTimestamp":0
        }
        """)
        let encoded = try jsonObject(balances)

        XCTAssertEqual(balances.currentBalance, CurrencyAmount(amount: StarsAmount(value: 7, nanos: 300_000_000), currency: .stars))
        XCTAssertEqual(balances.availableBalance, CurrencyAmount(amount: StarsAmount(value: 12, nanos: 0), currency: .ton))
        XCTAssertEqual(balances.overallRevenue.amount.value, 9_007_199_254_740_993)
        XCTAssertEqual(balances.overallRevenue.currency, .stars)
        XCTAssertTrue(balances.withdrawEnabled)
        XCTAssertEqual(balances.nextWithdrawalTimestamp, 0)
        XCTAssertEqual(Set(encoded.keys), ["currentBalance", "availableBalance", "overallRevenue", "withdrawEnabled", "nextWithdrawalTimestamp"])
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func jsonObject<Value: Encodable>(_ value: Value) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
