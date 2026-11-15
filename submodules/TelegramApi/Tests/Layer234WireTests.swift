import Foundation
import XCTest
@testable import TelegramApi

final class Layer234WireTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        return Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
    }

    func testTranscriptionModelRequestAndVectorResponse() throws {
        let (_, payload, response) = Api.functions.messages.getTranscriptionModels(version: 7)
        XCTAssertEqual(payload.makeData(), bytes("21 63 1f 08 07 00 00 00"))
        let empty = try XCTUnwrap(response.parse(Buffer(data: bytes("15 c4 b5 1c 00 00 00 00"))))
        XCTAssertTrue(empty.isEmpty)

        let raw = bytes("15 c4 b5 1c 01 00 00 00 15 6f c1 00 71 c8 f8 36 2a 00 00 00 00 00 00 00 15 c4 b5 1c 02 00 00 00 02 65 6e 00 02 75 7a 00 08 00 00 00")
        let models = try XCTUnwrap(response.parse(Buffer(data: raw)))
        XCTAssertEqual(models.count, 1)
        guard case let .transcriptionModel(model) = models.first,
              case let .documentEmpty(document) = model.document else {
            return XCTFail("Expected the fixture transcription model")
        }
        XCTAssertEqual(document.id, 42)
        XCTAssertEqual(model.languages, ["en", "uz"])
        XCTAssertEqual(model.version, 8)
        XCTAssertNil(response.parse(Buffer(data: Data(raw.dropLast()))))

        let buffer = Buffer()
        models[0].serialize(buffer, true)
        XCTAssertEqual(buffer.makeData(), Data(raw.dropFirst(8)))
    }

    func testBotProfileWidgetQueryWireFormat() throws {
        let queryType = Api.WidgetQueryType.widgetQueryTypeData(.init(flags: 1))
        let (_, payload, response) = Api.functions.bots.getProfileWidgetQueryAnswer(
            bot: .inputUserSelf, queryType: queryType, data: Buffer(data: Data("ask".utf8))
        )
        XCTAssertEqual(payload.makeData(), bytes("74 80 74 85 3f b1 c1 f7 0b cf d8 16 01 00 00 00 03 61 73 6b"))

        let reply = try XCTUnwrap(response.parse(Buffer(data: bytes("23 30 b7 95 01 00 00 00 02 7b 7d 00"))))
        guard case let .botWidgetQueryAnswer(answer) = reply else {
            return XCTFail("Expected the widget query answer")
        }
        XCTAssertEqual(answer.result, "{}")
    }

    func testBotProfileWidgetPublicDataWireFormat() throws {
        let (_, payload, response) = Api.functions.bots.getProfileWidgetPublicData(bot: .inputUserSelf, hash: 42)
        XCTAssertEqual(payload.makeData(), bytes("73 d7 a0 72 3f b1 c1 f7 2a 00 00 00 00 00 00 00"))

        let unchanged = try XCTUnwrap(response.parse(Buffer(data: bytes("57 6e 19 b9 1e 00 00 00"))))
        guard case let .widgetPublicDataNotModified(notModified) = unchanged else {
            return XCTFail("Expected unchanged widget public data")
        }
        XCTAssertEqual(notModified.period, 30)

        let updated = try XCTUnwrap(response.parse(Buffer(data: bytes("ff 3b 49 04 2b 00 00 00 00 00 00 00 02 7b 7d 00 1e 00 00 00"))))
        guard case let .widgetPublicData(data) = updated else {
            return XCTFail("Expected updated widget public data")
        }
        XCTAssertEqual(data.hash, 43)
        XCTAssertEqual(data.data, "{}")
        XCTAssertEqual(data.period, 30)
    }

    func testBotProfileWidgetEditsWireFormat() {
        let (_, withoutCacheTime, _) = Api.functions.bots.editProfileWidgetData(flags: 0, cacheTime: nil, publicData: "{}")
        XCTAssertEqual(withoutCacheTime.makeData(), bytes("72 95 ff 35 00 00 00 00 02 7b 7d 00"))

        let (_, withCacheTime, response) = Api.functions.bots.editProfileWidgetData(flags: 1, cacheTime: 60, publicData: "{}")
        XCTAssertEqual(withCacheTime.makeData(), bytes("72 95 ff 35 01 00 00 00 3c 00 00 00 02 7b 7d 00"))
        XCTAssertEqual(response.parse(Buffer(data: bytes("b5 75 72 99"))), .boolTrue)

        let (_, chatData, chatResponse) = Api.functions.bots.editProfileWidgetChatData(userId: .inputUserSelf, chatData: "{}")
        XCTAssertEqual(chatData.makeData(), bytes("59 23 c2 fc 3f b1 c1 f7 02 7b 7d 00"))
        XCTAssertEqual(chatResponse.parse(Buffer(data: bytes("37 97 79 bc"))), .boolFalse)
    }

    func testSavedGiftSaleFilters() {
        let cases: [(Int32, String)] = [
            (0, "00 00 00 00"),
            (1 << 11, "00 08 00 00"),
            (1 << 12, "00 10 00 00")
        ]
        for (flags, fields) in cases {
            let (_, payload, _) = Api.functions.payments.getSavedStarGifts(
                flags: flags, peer: .inputPeerSelf, collectionId: nil, offset: "", limit: 24
            )
            XCTAssertEqual(payload.makeData(), bytes("69 e5 19 a3 " + fields + " c9 7e a0 7d 00 00 00 00 18 00 00 00"))
        }
    }

    func testOnchainBuyRecipientAndFixedSaleReply() throws {
        let (_, selfPayload, _) = Api.functions.payments.buyStarGiftOnchain(
            flags: 0, slug: "lot", expectedAmount: 42, peer: nil
        )
        XCTAssertEqual(selfPayload.makeData(), bytes("31 a5 e8 f6 00 00 00 00 03 6c 6f 74 2a 00 00 00 00 00 00 00"))

        let (_, recipientPayload, response) = Api.functions.payments.buyStarGiftOnchain(
            flags: 1, slug: "lot", expectedAmount: 42, peer: .inputPeerUser(.init(userId: 5, accessHash: 7))
        )
        XCTAssertEqual(recipientPayload.makeData(), bytes("31 a5 e8 f6 01 00 00 00 03 6c 6f 74 2a 00 00 00 00 00 00 00 4c a5 e8 dd 05 00 00 00 00 00 00 00 07 00 00 00 00 00 00 00"))

        let reply = try XCTUnwrap(response.parse(Buffer(data: bytes("b7 c2 f9 82 01 00 00 00 03 6c 6f 74 15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00"))))
        guard case let .starGiftOnchainFixedSalePayload(payload) = reply else {
            return XCTFail("Expected the fixed sale payload")
        }
        XCTAssertEqual(payload.saleAddress, "lot")
        XCTAssertTrue(payload.messages.isEmpty)
        XCTAssertEqual(payload.gaslessMessages?.count, 0)
    }

    func testWalletGiftPriceChangeWithOptionalOldPrice() throws {
        let cases: [(Int64?, String)] = [
            (nil, "00 00 00 00"),
            (12, "01 00 00 00 0c 00 00 00 00 00 00 00")
        ]
        for (oldPrice, fields) in cases {
            let raw = bytes("bd 59 0a 48 " + fields + " 2a 00 00 00 00 00 00 00")
            let parsed = try XCTUnwrap(Api.parse(Buffer(data: raw)) as? Api.WalletOnchainGiftAction)
            guard case let .walletOnchainGiftActionChangePrice(price) = parsed else {
                return XCTFail("Expected a price change")
            }
            XCTAssertEqual(price.oldPrice, oldPrice)
            XCTAssertEqual(price.newPrice, 42)
            let buffer = Buffer()
            parsed.serialize(buffer, true)
            XCTAssertEqual(buffer.makeData(), raw)
        }
    }
}
