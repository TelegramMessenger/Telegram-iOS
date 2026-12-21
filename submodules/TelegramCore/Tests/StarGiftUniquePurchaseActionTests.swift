import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class StarGiftUniquePurchaseActionTests: XCTestCase {
    func testLayer234GiftPurchaseAndAssignmentSurviveStorage() throws {
        let saved: Int32 = 1 << 2
        let assigned: Int32 = 1 << 13
        let fromOffer: Int32 = 1 << 14
        let cases: [(name: String, flags: Int32, resaleAmount: CurrencyAmount?)] = [
            ("Fixed sale", saved | assigned, .init(amount: .init(value: 13_000_000_000, nanos: 0), currency: .ton)),
            ("Accepted on-chain offer", saved | assigned | fromOffer, .init(amount: .init(value: 4_123_456_789, nanos: 0), currency: .ton)),
            ("Assignment", saved | assigned, nil),
            ("Assignment with an offer flag", saved | assigned | fromOffer, nil),
            ("Off-chain offer", fromOffer, .init(amount: .init(value: 250, nanos: 500_000_000), currency: .stars))
        ]

        for test in cases {
            let wire = Buffer()
            wire.appendInt32(0x7e1c1187)
            wire.appendInt32(test.flags | (test.resaleAmount == nil ? 0 : 1 << 8))
            wire.appendInt32(Int32(bitPattern: 0xc6f3afb3)) // starGiftUnique#c6f3afb3
            wire.appendInt32(0)
            wire.appendInt64(100)
            wire.appendInt64(5)
            for field in ["Birthday Cake", "BirthdayCake-237"] {
                let bytes = Array(field.utf8)
                let padding = (4 - (bytes.count + 1) % 4) % 4
                wire.appendBuffer(Buffer(data: Data([UInt8(bytes.count)] + bytes + Array(repeating: 0, count: padding))))
            }
            wire.appendInt32(237)
            wire.appendInt32(0x1cb5c415)
            wire.appendInt32(0)
            wire.appendInt32(250)
            wire.appendInt32(1000)
            if let price = test.resaleAmount {
                switch price.currency {
                case .ton:
                    wire.appendInt32(0x74aee3e0)
                    wire.appendInt64(price.amount.value)
                case .stars:
                    wire.appendInt32(Int32(bitPattern: 0xbbb6b4a3))
                    wire.appendInt64(price.amount.value)
                    wire.appendInt32(price.amount.nanos)
                }
            }

            let apiAction = try XCTUnwrap(Api.parse(wire) as? Api.MessageAction, test.name)
            let roundTripWire = Buffer()
            apiAction.serialize(roundTripWire, true)
            XCTAssertEqual(roundTripWire.makeData(), wire.makeData(), test.name)

            let action = try XCTUnwrap(telegramMediaActionFromApiAction(apiAction)?.action, test.name)
            let encoder = PostboxEncoder()
            action.encode(encoder)
            let decoded = TelegramMediaActionType(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
            XCTAssertEqual(decoded, action, test.name)
            guard case let .starGiftUnique(gift, _, _, isSaved, _, _, _, _, _, _, _, price, _, _, _, isAssigned, isFromOffer, _, _, _, _, _) = decoded,
                  case let .unique(unique) = gift else {
                XCTFail("Missing unique gift for \(test.name)")
                continue
            }
            XCTAssertEqual(unique.number, 237, test.name)
            XCTAssertEqual(isSaved, test.flags & saved != 0, test.name)
            XCTAssertEqual(isAssigned, test.flags & assigned != 0, test.name)
            XCTAssertEqual(isFromOffer, test.flags & fromOffer != 0, test.name)
            XCTAssertEqual(price, test.resaleAmount, test.name)
        }
    }
}
