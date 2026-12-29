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

    func testCurrentFullUserWireFormat() throws {
        let (_, _, response) = Api.functions.users.getFullUser(id: .inputUserSelf)
        let raw = bytes(
            "2e 15 6d 3b ad 74 c7 12 00 00 00 00 00 00 00 00 " +
            "09 00 00 00 00 00 00 00 4b c8 41 24 00 00 00 00 " +
            "0c 2c 62 99 00 00 00 00 00 00 00 00 " +
            "15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00"
        )
        let parsed = try XCTUnwrap(response.parse(Buffer(data: raw)))
        guard case let .userFull(result) = parsed, case let .userFull(user) = result.fullUser else {
            return XCTFail("Expected the current full user")
        }
        XCTAssertEqual(user.id, 9)
        let buffer = Buffer()
        parsed.serialize(buffer, true)
        XCTAssertEqual(buffer.makeData(), raw)
    }

    func testSavedGiftFiltersAndContinuation() {
        let (_, firstPage, _) = Api.functions.payments.getSavedStarGifts(
            flags: 0, giftIds: nil, attributes: nil, peer: .inputPeerSelf, collectionId: nil, offset: "", limit: 24
        )
        XCTAssertEqual(firstPage.makeData(), bytes("08 99 f8 d3 00 00 00 00 c9 7e a0 7d 00 00 00 00 18 00 00 00"))

        let (_, unique, _) = Api.functions.payments.getSavedStarGifts(
            flags: (1 << 2) | (1 << 7) | (1 << 8), giftIds: nil, attributes: nil, peer: .inputPeerSelf, collectionId: nil, offset: "", limit: 24
        )
        XCTAssertEqual(unique.makeData(), bytes("08 99 f8 d3 84 01 00 00 c9 7e a0 7d 00 00 00 00 18 00 00 00"))

        let (_, continuation, _) = Api.functions.payments.getSavedStarGifts(
            flags: 0, giftIds: nil, attributes: nil, peer: .inputPeerSelf, collectionId: nil, offset: "profile:p2", limit: 24
        )
        XCTAssertEqual(continuation.makeData(), bytes("08 99 f8 d3 00 00 00 00 c9 7e a0 7d 0a 70 72 6f 66 69 6c 65 3a 70 32 00 18 00 00 00"))
    }

    func testOnchainBuyRecipientAndFixedSaleReply() throws {
        let (_, selfPayload, _) = Api.functions.payments.buyStarGiftOnchain(
            flags: 0, slug: "lot", expectedAmount: 42, peer: nil, message: nil
        )
        XCTAssertEqual(selfPayload.makeData(), bytes("69 a3 76 5c 00 00 00 00 03 6c 6f 74 2a 00 00 00 00 00 00 00"))

        let recipient = Api.InputPeer.inputPeerUser(.init(userId: 5, accessHash: 7))
        let recipientFields = "03 6c 6f 74 2a 00 00 00 00 00 00 00 4c a5 e8 dd 05 00 00 00 00 00 00 00 07 00 00 00 00 00 00 00"
        let caption = Api.TextWithEntities.textWithEntities(.init(text: "Hi!", entities: [.messageEntityBold(.init(offset: 0, length: 2))]))
        let captionFields = "46 31 1f 75 03 48 69 21 15 c4 b5 1c 01 00 00 00 c9 0b 61 bd 00 00 00 00 02 00 00 00"

        for (flags, flagByte, message) in [(1 as Int32, "01", nil), (3, "03", caption), (5, "05", nil), (7, "07", caption)] {
            let (_, request, _) = Api.functions.payments.buyStarGiftOnchain(flags: flags, slug: "lot", expectedAmount: 42, peer: recipient, message: message)
            let expected = "69 a3 76 5c \(flagByte) 00 00 00 \(recipientFields)" + (message == nil ? "" : " \(captionFields)")
            XCTAssertEqual(request.makeData(), bytes(expected))
        }

        let (_, _, response) = Api.functions.payments.buyStarGiftOnchain(flags: 7, slug: "lot", expectedAmount: 42, peer: recipient, message: caption)
        let mintReply = try XCTUnwrap(response.parse(Buffer(data: bytes("f0 56 13 3d 00 00 00 00 03 6c 6f 74 2a 00 00 00 00 00 00 00 01 ff 00 00"))))
        guard case let .starGiftOnchainSalePayload(mint) = mintReply else {
            return XCTFail("Expected the mint sale payload")
        }
        XCTAssertEqual(mint.nftAddress, "lot")
        XCTAssertEqual(mint.amount, 42)
        XCTAssertEqual(mint.payload.makeData(), Data([0xff]))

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
        raw.appendInt32(Int32(bitPattern: 0xc6f3afb3)) // starGiftUnique#c6f3afb3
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
