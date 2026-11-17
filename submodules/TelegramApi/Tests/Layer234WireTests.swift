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

    func testWalletNftFirstPageWithOwnFixedSale() throws {
        let (_, payload, response) = Api.functions.wallet.getNfts(offset: "", limit: 1)
        XCTAssertEqual(payload.makeData(), bytes("a4 f3 12 8c 00 00 00 00 01 00 00 00"))
        let (_, zeroOffsetPayload, _) = Api.functions.wallet.getNfts(offset: "0", limit: 1)
        XCTAssertEqual(zeroOffsetPayload.makeData(), bytes("a4 f3 12 8c 01 30 00 00 01 00 00 00"))

        let raw = Buffer()
        raw.appendInt32(0x794d486f)
        raw.appendInt32(1)
        raw.appendInt32(0x1cb5c415)
        raw.appendInt32(2)

        let saleFlags: Int32 = (1 << 17) | (1 << 19) | (1 << 21) | (1 << 4)
        raw.appendInt32(0x173dfaf3)
        raw.appendInt32(1 << 9)
        serializeString("sale-nft", buffer: raw, boxed: false)
        serializeString("seller-wallet", buffer: raw, boxed: false)
        serializeString("1", buffer: raw, boxed: false)
        raw.appendInt32(Int32(bitPattern: 0x87214192))
        raw.appendInt32(saleFlags)
        raw.appendInt64(1)
        raw.appendInt64(2)
        serializeString("Gift", buffer: raw, boxed: false)
        serializeString("Gift-3", buffer: raw, boxed: false)
        raw.appendInt32(3)
        raw.appendInt32(0x1cb5c415)
        raw.appendInt32(0)
        raw.appendInt32(4)
        raw.appendInt32(5)
        raw.appendInt32(0x1cb5c415)
        raw.appendInt32(1)
        raw.appendInt32(0x74aee3e0)
        raw.appendInt64(42)

        raw.appendInt32(0x173dfaf3)
        raw.appendInt32(0)
        serializeString("ordinary-nft", buffer: raw, boxed: false)
        serializeString("seller-wallet", buffer: raw, boxed: false)
        serializeString("2", buffer: raw, boxed: false)
        serializeString("next", buffer: raw, boxed: false)

        let page = try XCTUnwrap(response.parse(raw))
        guard case let .nftItems(pageData) = page else {
            return XCTFail("Expected a wallet page")
        }
        XCTAssertEqual(pageData.nextOffset, "next")
        XCTAssertEqual(pageData.items.count, 2)
        guard case let .nftItem(saleItem)? = pageData.items.first,
              case let .starGiftUnique(saleGift)? = saleItem.gift,
              case let .starsTonAmount(price)? = saleGift.resellAmount?.first,
              case let .nftItem(ordinaryItem)? = pageData.items.last else {
            return XCTFail("Expected the seller's gift followed by an ordinary NFT")
        }
        XCTAssertEqual(saleGift.flags, saleFlags)
        XCTAssertEqual(saleItem.ownerAddress, "seller-wallet")
        XCTAssertEqual(price.amount, 42)
        XCTAssertEqual(ordinaryItem.address, "ordinary-nft")
        XCTAssertNil(ordinaryItem.gift)

        let (_, nextPayload, nextResponse) = Api.functions.wallet.getNfts(offset: "next", limit: 1)
        XCTAssertEqual(nextPayload.makeData(), bytes("a4 f3 12 8c 04 6e 65 78 74 00 00 00 01 00 00 00"))
        let terminal = try XCTUnwrap(nextResponse.parse(Buffer(data: bytes("6f 48 4d 79 00 00 00 00 15 c4 b5 1c 00 00 00 00"))))
        guard case let .nftItems(terminalData) = terminal else {
            return XCTFail("Expected a terminal wallet page")
        }
        XCTAssertNil(terminalData.nextOffset)
        XCTAssertTrue(terminalData.items.isEmpty)

        let encoded = Buffer()
        page.serialize(encoded, true)
        XCTAssertEqual(encoded.makeData(), raw.makeData())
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
