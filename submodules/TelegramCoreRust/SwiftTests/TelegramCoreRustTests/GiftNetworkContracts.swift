import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func giftWireBytes(_ bytes: Data) -> Data {
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func giftString(_ value: String) -> Data {
    giftWireBytes(Data(value.utf8))
}

private func giftPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func giftInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func giftBySlug(_ slug: String) -> Data {
    wireWords(0x2085c238) + giftString(slug)
}

private func giftByMessage(_ id: UInt32) -> Data {
    wireWords(0x69279795, id)
}

private func giftByPeer(_ peer: Int64, _ id: Int64) -> Data {
    wireWords(0xf101aa7f) + giftInputPeer(peer) + wireLong(id)
}

private func giftStars(_ value: Int64, nanos: UInt32 = 0) -> Data {
    wireWords(0xbbb6b4a3) + wireLong(value) + wireWords(nanos)
}

private func giftTon(_ value: Int64) -> Data {
    wireWords(0x74aee3e0) + wireLong(value)
}

private func giftDocument(_ id: Int64) -> Data {
    var bytes = wireWords(0x8fd4c4d8, 0) + wireLong(id) + wireLong(143)
    bytes += giftWireBytes(Data([4, 7])) + wireWords(7200) + giftString("image/png")
    bytes += wireLong(321) + wireWords(4) + wireVector([])
    return bytes
}

private func giftGenericWire(id: Int64 = 21, rich: Bool = false, missingFile: Bool = false) -> Data {
    var data = wireWords(0x313a9547, rich ? 0x7fff : 0) + wireLong(id)
    data += missingFile ? wireWords(0x36f8c871) + wireLong(41) : giftDocument(41)
    data += wireLong(9_007_199_254_740_993)
    if rich { data += wireWords(2, 7) + wireLong(3) }
    data += wireLong(15)
    if rich {
        data += wireWords(20, 21) + wireLong(22) + wireLong(23) + giftString("Fixture Gift")
        data += giftPeer(24) + wireWords(25, 26, 27) + giftString("fixture-auction") + wireWords(28, 29, 30)
        data += wireWords(0xaff56398, 0xfffffff0, 31, 32)
    }
    return data
}

private func giftBackdrop(_ rarity: Data = wireWords(0x36437737, 97)) -> Data {
    wireWords(0x9f2504e4) + giftString("Ink") + wireWords(7, 8, 9, 10, 11) + rarity
}

private func giftText(_ text: String, entities: [Data] = []) -> Data {
    wireWords(0x751f3146) + giftString(text) + wireVector(entities)
}

private func giftUniqueWire(id: Int64 = 9_007_199_254_740_995, slug: String = "fixture-4", rich: Bool = false) -> Data {
    var data = wireWords(0xc6f3afb3, rich ? 0x7d7fbf : 0)
    if rich { data += wireLong(91) + wireWords(200) }
    data += wireLong(id) + wireLong(21) + giftString("Unique Fixture") + giftString(slug) + wireWords(4)
    if rich { data += giftPeer(41) + giftString("Fixture Owner") + giftString("fixture-owner-address") }
    data += wireVector([giftBackdrop()]) + wireWords(4, 16)
    if rich {
        data += giftString("fixture-gift-address") + wireVector([giftStars(72, nanos: 4), giftTon(88)])
        data += giftPeer(42) + wireLong(112) + giftString("USD") + wireLong(113) + giftPeer(43)
        data += wireWords(0xb9c0639a, 3) + wireLong(1) + wireLong(2) + wireLong(3)
        data += wireWords(0xfffffff0) + wireVector([wireWords(0xfffffff1), wireWords(12)])
        data += wireWords(0xfffffff2) + wireVector([wireWords(13)])
        data += giftPeer(44) + wireWords(45, 46) + wireLong(114)
    }
    return data
}

private func giftUpdates(_ updates: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private func giftPaymentForm(id: Int64, currency: String, amount: Int64) -> Data {
    let price = wireWords(0xcb296bf8) + giftString("Gift") + wireLong(amount)
    return wireWords(0xb425cfe1) + wireLong(id) + wireWords(0x049ee584, 0) + giftString(currency) + wireVector([price])
}

private func uniqueGiftUpdate(messageId: UInt32, savedId: Int64? = nil, crafted: Bool) -> Data {
    let flags: UInt32 = 0x6961c | (savedId == nil ? 0 : 0x80) | (crafted ? 0x10000 : 0)
    var data = wireWords(0x1f2b0afd, 0x7a800e0a, 2, messageId) + giftPeer(41) + wireWords(7200, 0x7e1c1187, flags)
    data += giftUniqueWire() + wireWords(31) + wireLong(32)
    if let savedId { data += giftPeer(41) + wireLong(savedId) }
    data += wireWords(33, 34) + wireLong(35) + wireWords(36)
    data += giftText("Result", entities: [wireWords(0xbd610bc9, 0, 6)])
    return data + wireWords(0, 0)
}

private func savedGiftWire(_ gift: Data, savedId: Int64) -> Data {
    wireWords(0x41df43fc, 2062) + giftPeer(41) + wireWords(7201) + gift + giftText("Stored") + wireWords(55) + wireLong(savedId)
}

final class GiftNetworkContracts: OfflineAccountCase {
    func testGiftCatalogStoresValidGiftsAndReusesTheHashUntilAForcedRefresh() throws {
        try withAccount { account, engine in
            let method = "payments.getStarGifts"
            let firstList = wireWords(0x2ed82995, 818) + wireVector([giftGenericWire(rich: true), giftGenericWire(id: 77, missingFile: true)])
                + wireVector([]) + wireVector([wireWords(0xd3bc4b7a) + wireLong(24)])
            let newList = wireWords(0x2ed82995, 900) + wireVector([giftGenericWire(id: 31)]) + wireVector([]) + wireVector([])
            engine.enqueue(method, [.value(firstList), .value(wireWords(0xa388a368)), .error("FIXTURE_REJECTED"), .rpcError(500, "FIXTURE_INTERNAL"), .value(newList)])
            XCTAssertNil(try first(_internal_cachedStarGifts(postbox: account.postbox)))
            XCTAssertEqual(try first(synchronizeStarGiftsOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, sendsHash: true)), .answered(nextMillis: nil))
            let cache = try XCTUnwrap(first(_internal_cachedStarGifts(postbox: account.postbox)))
            XCTAssertEqual(cache.hashValue, 818)
            XCTAssertEqual(cache.items.map(\.giftId), [21])
            guard case let .generic(gift)? = cache.items.first else { return XCTFail("Expected generic gift") }
            XCTAssertEqual(gift.title, "Fixture Gift")
            XCTAssertEqual(gift.file.fileId.id, 41)
            XCTAssertEqual(gift.price, 9_007_199_254_740_993)
            XCTAssertEqual(gift.convertStars, 15)
            XCTAssertEqual(gift.flags.rawValue, 31)
            XCTAssertEqual(gift.availability, .init(remains: 2, total: 7, resale: 3, minResaleStars: 23))
            XCTAssertEqual(gift.soldOut, .init(firstSale: 20, lastSale: 21))
            XCTAssertEqual(gift.upgradeStars, 22)
            XCTAssertEqual(gift.releasedBy, PeerId(24))
            XCTAssertEqual(gift.perUserLimit, .init(total: 25, remains: 26))
            XCTAssertEqual(gift.lockedUntilDate, 27)
            XCTAssertEqual(gift.auctionSlug, "fixture-auction")
            XCTAssertEqual(gift.auctionGiftsPerRound, 28)
            XCTAssertEqual(gift.auctionStartDate, 29)
            XCTAssertEqual(gift.upgradeVariantsCount, 30)
            XCTAssertEqual(gift.background, .init(centerColor: -16, edgeColor: 31, textColor: 32))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(24))?.id }), PeerId(24))

            let retainedOutcomes: [RefreshOutcome] = [.answered(nextMillis: nil), .refused, .failed]
            for outcome in retainedOutcomes {
                XCTAssertEqual(try first(synchronizeStarGiftsOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, sendsHash: true)), outcome)
                XCTAssertEqual(try first(_internal_cachedStarGifts(postbox: account.postbox)), cache)
            }
            XCTAssertEqual(try first(synchronizeStarGiftsOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, sendsHash: false)), .answered(nextMillis: nil))
            let refreshed = try XCTUnwrap(first(_internal_cachedStarGifts(postbox: account.postbox)))
            XCTAssertEqual(refreshed.hashValue, 900)
            XCTAssertEqual(refreshed.items.map(\.giftId), [31])
            let payloads: [Data] = [wireWords(0xc4563590, 0), wireWords(0xc4563590, 818), wireWords(0xc4563590, 818), wireWords(0xc4563590, 818), wireWords(0xc4563590, 0)]
            XCTAssertEqual(engine.payloads(method), payloads)
        }
    }

    func testUniqueLookupCachesRichGiftAndRejectsWrongKindAndRpcErrors() throws {
        try withAccount { account, engine in
            let method = "payments.getUniqueStarGift"
            let slug = "fixture-4"
            let response = wireWords(0x416c56e8) + giftUniqueWire(rich: true) + wireVector([]) + wireVector([])
            let wrongKind = wireWords(0x416c56e8) + giftGenericWire() + wireVector([]) + wireVector([])
            engine.enqueue(method, [.value(response), .value(wrongKind), .error("STARGIFT_ALREADY_BURNED"), .error("STARGIFT_SLUG_INVALID"), .error("FIXTURE_REJECTED")])
            XCTAssertNil(try first(_internal_cachedUniqueStarGift(account: account, slug: slug)))

            let gift = try value(_internal_getUniqueStarGift(account: account, slug: slug))
            XCTAssertEqual(gift.id, 9_007_199_254_740_995)
            XCTAssertEqual(gift.giftId, 21)
            XCTAssertEqual(gift.owner, .address("fixture-owner-address"))
            XCTAssertEqual(gift.availability, .init(issued: 4, total: 16))
            XCTAssertEqual(gift.flags.rawValue, 31)
            XCTAssertTrue(gift.resellForTonOnly)
            XCTAssertEqual(gift.resellAmounts, [currency(72, nanos: 4, .stars), currency(88, .ton)])
            XCTAssertEqual(gift.releasedBy, PeerId(42))
            XCTAssertEqual(gift.valueAmount, 112)
            XCTAssertEqual(gift.valueCurrency, "USD")
            XCTAssertEqual(gift.valueUsdAmount, 113)
            XCTAssertEqual(gift.themePeerId, PeerId(43))
            XCTAssertEqual(gift.hostPeerId, PeerId(44))
            XCTAssertEqual(gift.minOfferStars, 45)
            XCTAssertEqual(gift.minOfferNanotons, 91)
            XCTAssertEqual(gift.feeBps, 200)
            XCTAssertEqual(gift.craftChancePermille, 46)
            XCTAssertEqual(gift.valueWeekAgoUsdAmount, 114)
            XCTAssertEqual(gift.peerColor?.accentColor, 0xfffffff0)
            XCTAssertEqual(gift.peerColor?.colors, [0xfffffff1, 12])
            XCTAssertEqual(gift.peerColor?.darkAccentColor, 0xfffffff2)
            XCTAssertEqual(gift.peerColor?.darkColors, [13])
            XCTAssertEqual(try first(_internal_cachedUniqueStarGift(account: account, slug: slug)), gift)

            for expected in ["invalidSlug", "alreadyBurned", "invalidSlug", "generic"] {
                XCTAssertEqual(try failureName(_internal_getUniqueStarGift(account: account, slug: slug)), expected)
                XCTAssertEqual(try first(_internal_cachedUniqueStarGift(account: account, slug: slug)), gift)
            }
            let expected: [Data] = Array(repeating: wireWords(0xa1974d72) + giftString(slug), count: 5)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testUnlistedPageFiltersGiftKindAndSendsEveryAttributeDiscriminator() throws {
        try withAccount { account, engine in
            let method = "payments.getUnlistedStarGifts"
            let giftIds: [Int64] = [21, 9_007_199_254_740_993]
            let attributes: [ResaleGiftsContext.Attribute] = [.model(71), .pattern(72), .backdrop(73)]
            let mixed = wireWords(0xff089caa, 1, 9) + wireVector([giftGenericWire(), giftUniqueWire(), giftUniqueWire(id: 79, slug: "other")])
                + giftString("cursor") + wireVector([]) + wireVector([])
            let empty = wireWords(0xff089caa, 0, 0) + wireVector([]) + wireVector([]) + wireVector([])
            engine.enqueue(method, [.value(mixed), .value(empty), .error("FIXTURE_REJECTED")])
            let result = try XCTUnwrap(first(_internal_getUnlistedStarGifts(account: account, giftIds: giftIds, attributes: attributes, offerable: true, offset: "", limit: 12)))
            XCTAssertEqual(result.gifts.map(\.slug), ["fixture-4", "other"])
            XCTAssertEqual(result.gifts.map(\.id), [9_007_199_254_740_995, 79])
            XCTAssertEqual(result.count, 9)
            XCTAssertEqual(result.nextOffset, "cursor")
            let end = try XCTUnwrap(first(_internal_getUnlistedStarGifts(account: account, giftIds: giftIds, attributes: [], offerable: false, offset: "cursor", limit: 12)))
            XCTAssertTrue(end.gifts.isEmpty)
            XCTAssertEqual(end.count, 0)
            XCTAssertNil(end.nextOffset)
            XCTAssertNil(try first(_internal_getUnlistedStarGifts(account: account, giftIds: [], attributes: [], offerable: false, offset: "", limit: 1)))
            let expected: [Data] = [
                wireWords(0xfb9efc85, 3) + wireVector(giftIds.map(wireLong)) + wireVector([wireWords(0x48aaae3c) + wireLong(71), wireWords(0x4a162433) + wireLong(72), wireWords(0x1f01c757, 73)]) + giftString("") + wireWords(12),
                wireWords(0xfb9efc85, 0) + wireVector(giftIds.map(wireLong)) + giftString("cursor") + wireWords(12),
                wireWords(0xfb9efc85, 0) + wireVector([]) + giftString("") + wireWords(1)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testValueInfoReadsEveryOptionalFieldAndDistinguishesErrorFromZero() throws {
        try withAccount { account, engine in
            let method = "payments.getUniqueStarGiftValueInfo"
            var rich = wireWords(0x512fe446, 127) + giftString("USD") + wireLong(9_007_199_254_740_993)
            rich += wireWords(10) + wireLong(11) + wireLong(12) + wireWords(13) + wireLong(14) + wireLong(15) + wireLong(16)
            rich += wireWords(17, 18) + giftString("https://example.invalid/market")
            let minimal = wireWords(0x512fe446, 0) + giftString("XTR") + wireLong(0) + wireWords(0) + wireLong(0) + wireLong(0)
            engine.enqueue(method, [.value(rich), .value(minimal), .error("FIXTURE_REJECTED")])

            let info = try XCTUnwrap(first(_internal_getUniqueStarGiftValueInfo(account: account, slug: "fixture")))
            XCTAssertTrue(info.isLastSaleOnFragment)
            XCTAssertTrue(info.valueIsAverage)
            XCTAssertEqual(info.value, 9_007_199_254_740_993)
            XCTAssertEqual(info.currency, "USD")
            XCTAssertEqual(info.initialSaleDate, 10)
            XCTAssertEqual(info.initialSaleStars, 11)
            XCTAssertEqual(info.initialSalePrice, 12)
            XCTAssertEqual(info.lastSaleDate, 13)
            XCTAssertEqual(info.lastSalePrice, 14)
            XCTAssertEqual(info.floorPrice, 15)
            XCTAssertEqual(info.averagePrice, 16)
            XCTAssertEqual(info.listedCount, 17)
            XCTAssertEqual(info.fragmentListedCount, 18)
            XCTAssertEqual(info.fragmentListedUrl, "https://example.invalid/market")
            let zero = try XCTUnwrap(first(_internal_getUniqueStarGiftValueInfo(account: account, slug: "fixture")))
            XCTAssertEqual(zero.value, 0)
            XCTAssertFalse(zero.isLastSaleOnFragment)
            XCTAssertFalse(zero.valueIsAverage)
            XCTAssertNil(zero.lastSaleDate)
            XCTAssertNil(zero.floorPrice)
            XCTAssertNil(zero.fragmentListedUrl)
            XCTAssertNil(try first(_internal_getUniqueStarGiftValueInfo(account: account, slug: "fixture")))
            let expected: [Data] = Array(repeating: wireWords(0x4365af6b) + giftString("fixture"), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testUpgradePreviewMapsAllAttributeKindsAndPreservesPriceLanes() throws {
        try withAccount { account, engine in
            let method = "payments.getStarGiftUpgradePreview"
            let model = wireWords(0x565251e2, 1) + giftString("Model") + giftDocument(31) + wireWords(0xf08d516b)
            let pattern = wireWords(0x4e7085ea) + giftString("Pattern") + giftDocument(32) + wireWords(0x78fbf3a8)
            let noModel = wireWords(0x565251e2, 0) + giftString("Skip") + wireWords(0x36f8c871) + wireLong(33) + wireWords(0xf08d516b)
            let noPattern = wireWords(0x4e7085ea) + giftString("Skip") + wireWords(0x36f8c871) + wireLong(34) + wireWords(0x78fbf3a8)
            let original = wireWords(0xe0bff26c, 3) + giftPeer(41) + giftPeer(42) + wireWords(7200)
                + giftText("Gift", entities: [wireWords(0xbd610bc9, 0, 4)])
            let attributes = [model, pattern, noModel, noPattern, giftBackdrop(wireWords(0xcef7e7a8)), giftBackdrop(wireWords(0xdbce6389)), giftBackdrop(), original]
            let prices = wireVector([wireWords(0x99ea331d, 20) + wireLong(9_007_199_254_740_993), wireWords(0x99ea331d, 10) + wireLong(7)])
            let next = wireVector([wireWords(0x99ea331d, 30) + wireLong(11)])
            engine.enqueue(method, [.value(wireWords(0x3de1dfed) + wireVector(attributes) + prices + next), .error("FIXTURE_REJECTED")])

            let preview = try XCTUnwrap(first(_internal_starGiftUpgradePreview(account: account, giftId: 21)))
            XCTAssertEqual(preview.attributes.count, 6)
            guard preview.attributes.count == 6,
                  case let .model(name, file, rarity, crafted) = preview.attributes[0],
                  case let .pattern(patternName, patternFile, patternRarity) = preview.attributes[1] else { return XCTFail("Expected model and pattern") }
            XCTAssertEqual(name, "Model")
            XCTAssertEqual(file.fileId.id, 31)
            XCTAssertEqual(rarity, .rare)
            XCTAssertTrue(crafted)
            XCTAssertEqual(patternName, "Pattern")
            XCTAssertEqual(patternFile.fileId.id, 32)
            XCTAssertEqual(patternRarity, .epic)
            XCTAssertEqual(preview.attributes[2], .backdrop(name: "Ink", id: 7, innerColor: 8, outerColor: 9, patternColor: 10, textColor: 11, rarity: .legendary))
            XCTAssertEqual(preview.attributes[3], .backdrop(name: "Ink", id: 7, innerColor: 8, outerColor: 9, patternColor: 10, textColor: 11, rarity: .uncommon))
            XCTAssertEqual(preview.attributes[4], .backdrop(name: "Ink", id: 7, innerColor: 8, outerColor: 9, patternColor: 10, textColor: 11, rarity: .permille(97)))
            XCTAssertEqual(preview.attributes[5], .originalInfo(senderPeerId: PeerId(41), recipientPeerId: PeerId(42), date: 7200, text: "Gift", entities: [.init(range: 0..<4, type: .Bold)]))
            XCTAssertEqual(preview.prices.map(\.date), [20, 10])
            XCTAssertEqual(preview.prices.map(\.stars), [9_007_199_254_740_993, 7])
            XCTAssertEqual(preview.nextPrices.map(\.date), [30])
            XCTAssertEqual(preview.nextPrices.map(\.stars), [11])
            XCTAssertEqual(preview.withAttributes([]).prices, preview.prices)
            XCTAssertNil(try first(_internal_starGiftUpgradePreview(account: account, giftId: 21)))
            let expected: [Data] = Array(repeating: wireWords(0x9c9abcb1) + wireLong(21), count: 2)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testUpgradeAttributesEmitCachedThenRemoteAndOnlyStoreNonemptyAnswers() throws {
        try withAccount { account, engine in
            let method = "payments.getStarGiftUpgradeAttributes"
            let giftId: Int64 = 9_007_199_254_740_993
            let initial: [StarGift.UniqueGift.Attribute] = [.backdrop(name: "Ink", id: 7, innerColor: 8, outerColor: 9, patternColor: 10, textColor: 11, rarity: .permille(97))]
            let refreshed: [StarGift.UniqueGift.Attribute] = [.backdrop(name: "Ink", id: 7, innerColor: 8, outerColor: 9, patternColor: 10, textColor: 11, rarity: .rare)]
            let constructor = wireWords(0x46c6e36f)
            engine.enqueue(method, [
                .value(constructor + wireVector([giftBackdrop()])), .value(constructor + wireVector([giftBackdrop(wireWords(0xf08d516b))])),
                .value(constructor + wireVector([])), .error("FIXTURE_REJECTED")
            ])
            XCTAssertEqual(try values(_internal_getStarGiftUpgradeAttributes(account: account, giftId: giftId)), [initial])
            XCTAssertEqual(try values(_internal_getStarGiftUpgradeAttributes(account: account, giftId: giftId)), [initial, refreshed])
            XCTAssertEqual(try values(_internal_getStarGiftUpgradeAttributes(account: account, giftId: giftId)), [refreshed, []])
            XCTAssertEqual(try values(_internal_getStarGiftUpgradeAttributes(account: account, giftId: giftId)), [refreshed, nil])
            let key = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGiftUpgradesAttributes, key: ValueBoxKey(length: 8))
            key.key.setInt64(0, value: giftId)
            let cached = try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(CachedStartGiftUpgradeAttributes.self)?.attributes })
            XCTAssertEqual(cached, refreshed)
            let expected: [Data] = Array(repeating: wireWords(0x6d038b58) + wireLong(giftId), count: 4)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testCheckCanSendGiftPreservesServerReasonAndHandlesRpcFailure() throws {
        try withAccount { account, engine in
            let method = "payments.checkCanSendGift"
            let denial = wireWords(0xd5e58274) + giftText("Unavailable", entities: [wireWords(0xbd610bc9, 0, 11)])
            engine.enqueue(method, [.value(wireWords(0x374fa7ad)), .value(denial), .error("FIXTURE_REJECTED")])
            guard case .available = try first(_internal_checkCanSendStarGift(account: account, giftId: 21)),
                  case let .unavailable(text, entities) = try first(_internal_checkCanSendStarGift(account: account, giftId: 21)),
                  case let .unavailable(failedText, failedEntities) = try first(_internal_checkCanSendStarGift(account: account, giftId: 21)) else {
                return XCTFail("Unexpected gift availability response")
            }
            XCTAssertEqual(text, "Unavailable")
            XCTAssertEqual(entities, [.init(range: 0..<11, type: .Bold)])
            XCTAssertEqual(failedText, "")
            XCTAssertEqual(failedEntities, [])
            let expected: [Data] = Array(repeating: wireWords(0xc0c4edc9) + wireLong(21), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testConvertAndDeleteUpdateOnlyTheCorrectCachedGiftCount() throws {
        try withAccount { account, engine in
            try seedUsers([1000, 41], in: account)
            let own = account.peerId
            let other = PeerId(41)
            let unresolved = StarGiftReference.peer(peerId: PeerId(99), id: 7)
            let message = MessageId(peerId: other, namespace: Namespaces.Message.Cloud, id: 51)
            let convert = "payments.convertStarGift"
            let delete = "payments.deleteStarGift"
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [own, other], update: { id, _ in
                    CachedUserData().withUpdatedStarGiftsCount(id == own ? 1 : 2)
                })
            })

            XCTAssertTrue(try terminal(_internal_convertStarGift(account: account, reference: unresolved)))
            XCTAssertTrue(try terminal(_internal_deleteStarGift(account: account, reference: unresolved)))
            XCTAssertTrue(engine.payloads(convert).isEmpty)
            XCTAssertTrue(engine.payloads(delete).isEmpty)
            engine.enqueue(convert, [.value(wireWords(0xbc799737)), .error("FIXTURE_REJECTED"), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            for expected in [1, 1, 0, 0] as [Int32] {
                XCTAssertTrue(try terminal(_internal_convertStarGift(account: account, reference: .message(messageId: message))))
                XCTAssertEqual(try giftCount(account, peer: own), expected)
                XCTAssertEqual(try giftCount(account, peer: other), 2)
            }
            engine.enqueue(delete, [.value(wireWords(0xbc799737)), .error("FIXTURE_REJECTED"), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            for expected in [2, 2, 1] as [Int32] {
                XCTAssertTrue(try terminal(_internal_deleteStarGift(account: account, reference: .peer(peerId: other, id: 71))))
                XCTAssertEqual(try giftCount(account, peer: other), expected)
                XCTAssertEqual(try giftCount(account, peer: own), 0)
            }
            XCTAssertTrue(try terminal(_internal_deleteStarGift(account: account, reference: .slug(slug: "own"))))
            XCTAssertEqual(try giftCount(account, peer: own), 0)
            XCTAssertEqual(try giftCount(account, peer: other), 1)
            let expectedConvert: [Data] = Array(repeating: wireWords(0x74bf076b) + giftByMessage(51), count: 4)
            let expectedDelete: [Data] = Array(repeating: wireWords(0x3cdaf8aa) + giftByPeer(41, 71), count: 3) + [wireWords(0x3cdaf8aa) + giftBySlug("own")]
            XCTAssertEqual(engine.payloads(convert), expectedConvert)
            XCTAssertEqual(engine.payloads(delete), expectedDelete)
        }
    }

    func testSaveAndPinSerializeReferenceKindsInOrderAndSkipUnresolvedPeers() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let save = "payments.saveStarGift"
            let pin = "payments.toggleStarGiftsPinnedToTop"
            let message = StarGiftReference.message(messageId: MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 17))
            let resolved = StarGiftReference.peer(peerId: PeerId(41), id: 9_007_199_254_740_993)
            let missing = StarGiftReference.peer(peerId: PeerId(99), id: 9)
            let slug = StarGiftReference.slug(slug: "fixture")
            engine.enqueue(save, [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("FIXTURE_REJECTED")])
            engine.enqueue(pin, [.value(wireWords(0x997275b5)), .error("FIXTURE_REJECTED")])

            XCTAssertTrue(try terminal(_internal_updateStarGiftAddedToProfile(account: account, reference: missing, added: true)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftAddedToProfile(account: account, reference: message, added: true)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftAddedToProfile(account: account, reference: resolved, added: false)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftAddedToProfile(account: account, reference: slug, added: false)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftsPinnedToTop(account: account, peerId: PeerId(99), references: [message])))
            XCTAssertTrue(try terminal(_internal_updateStarGiftsPinnedToTop(account: account, peerId: PeerId(41), references: [slug, missing, resolved, message])))
            XCTAssertTrue(try terminal(_internal_updateStarGiftsPinnedToTop(account: account, peerId: PeerId(41), references: [])))
            let expectedSave: [Data] = [
                wireWords(0x2a2a697c, 0) + giftByMessage(17),
                wireWords(0x2a2a697c, 1) + giftByPeer(41, 9_007_199_254_740_993),
                wireWords(0x2a2a697c, 1) + giftBySlug("fixture")
            ]
            let expectedPin: [Data] = [
                wireWords(0x1513e7b0) + giftInputPeer(41) + wireVector([giftBySlug("fixture"), giftByPeer(41, 9_007_199_254_740_993), giftByMessage(17)]),
                wireWords(0x1513e7b0) + giftInputPeer(41) + wireVector([])
            ]
            XCTAssertEqual(engine.payloads(save), expectedSave)
            XCTAssertEqual(engine.payloads(pin), expectedPin)
        }
    }

    func testDisplayNotificationsAndDepositSetOnlyTheRequestedFlags() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let display = "payments.displayStarGift"
            let toggle = "payments.toggleChatStarGiftNotifications"
            let deposit = "payments.depositStarGift"
            let slug = "fixture"
            let bytes = Data([7, 0, 9])
            let response = wireWords(0x725bb4eb) + giftString("fixture-nft-address") + giftWireBytes(bytes) + wireLong(9_007_199_254_740_993)
            engine.enqueue(display, [.value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)), .error("FIXTURE_REJECTED")])
            engine.enqueue(toggle, [.value(wireWords(0x997275b5)), .error("FIXTURE_REJECTED")])
            engine.enqueue(deposit, [.value(response), .error("FIXTURE_REJECTED")])

            XCTAssertFalse(try terminal(_internal_displayStarGift(account: account, peerId: PeerId(99), slug: slug)))
            XCTAssertTrue(try terminal(_internal_displayStarGift(account: account, peerId: nil, slug: slug)))
            XCTAssertTrue(try terminal(_internal_displayStarGift(account: account, peerId: PeerId(41), slug: slug)))
            XCTAssertFalse(try terminal(_internal_displayStarGift(account: account, peerId: PeerId(41), slug: slug)))
            XCTAssertTrue(try terminal(_internal_toggleStarGiftsNotifications(account: account, peerId: PeerId(99), enabled: true)))
            XCTAssertTrue(try terminal(_internal_toggleStarGiftsNotifications(account: account, peerId: PeerId(41), enabled: true)))
            XCTAssertTrue(try terminal(_internal_toggleStarGiftsNotifications(account: account, peerId: PeerId(41), enabled: false)))
            XCTAssertEqual(try failureName(_internal_depositStarGift(account: account, peerId: PeerId(99), slug: slug, hideSender: true)), "generic")
            let payload = try value(_internal_depositStarGift(account: account, peerId: PeerId(41), slug: slug, hideSender: true))
            XCTAssertEqual(payload, StarGiftDepositPayload(nftAddress: "fixture-nft-address", payload: bytes, amount: 9_007_199_254_740_993))
            XCTAssertEqual(try failureName(_internal_depositStarGift(account: account, peerId: PeerId(41), slug: slug, hideSender: false)), "generic")

            let expectedDisplay: [Data] = [wireWords(0x4aa5f0fe, 0) + giftString(slug)]
                + Array(repeating: wireWords(0x4aa5f0fe, 1) + giftInputPeer(41) + giftString(slug), count: 2)
            let expectedToggle: [Data] = [wireWords(0x60eaefa1, 1) + giftInputPeer(41), wireWords(0x60eaefa1, 0) + giftInputPeer(41)]
            let expectedDeposit: [Data] = [wireWords(0xc0a2ea9f, 1) + giftInputPeer(41) + giftString(slug), wireWords(0xc0a2ea9f, 0) + giftInputPeer(41) + giftString(slug)]
            XCTAssertEqual(engine.payloads(display), expectedDisplay)
            XCTAssertEqual(engine.payloads(toggle), expectedToggle)
            XCTAssertEqual(engine.payloads(deposit), expectedDeposit)
        }
    }

    func testResalePriceUsesZeroForUnlistAndMapsOnlyValidResellTimestamps() throws {
        try withAccount { account, engine in
            let method = "payments.updateStarGiftPrice"
            let reference = StarGiftReference.slug(slug: "fixture")
            engine.enqueue(method, [.value(giftUpdates()), .value(giftUpdates()), .error("STARGIFT_RESELL_TOO_EARLY_2147483647"), .error("STARGIFT_RESELL_TOO_EARLY_bad")])
            XCTAssertTrue(try terminal(_internal_updateStarGiftResalePrice(account: account, reference: .peer(peerId: PeerId(99), id: 12), price: nil)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftResalePrice(account: account, reference: reference, price: nil)))
            XCTAssertTrue(try terminal(_internal_updateStarGiftResalePrice(account: account, reference: reference, price: currency(34, .ton))))
            let price = currency(55, nanos: 6, .stars)
            XCTAssertEqual(try failureName(_internal_updateStarGiftResalePrice(account: account, reference: reference, price: price)), "starGiftResellTooEarly(2147483647)")
            XCTAssertEqual(try failureName(_internal_updateStarGiftResalePrice(account: account, reference: reference, price: price)), "generic")
            let prefix = wireWords(0xedbe6ccb) + giftBySlug("fixture")
            let expected: [Data] = [prefix + giftStars(0), prefix + giftTon(34), prefix + giftStars(55, nanos: 6), prefix + giftStars(55, nanos: 6)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testTransferFallsBackToDirectOnlyForNoPaymentNeeded() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let transfer = "payments.transferStarGift"
            let form = "payments.getPaymentForm"
            let send = "payments.sendStarsForm"
            let peer = PeerId(41)
            let reference = StarGiftReference.slug(slug: "gift")
            engine.enqueue(transfer, [.value(giftUpdates()), .error("USER_DISALLOWED_STARGIFTS"), .error("FIXTURE_REJECTED"), .value(giftUpdates())])
            engine.enqueue(form, [.error("NO_PAYMENT_NEEDED"), .error("USER_DISALLOWED_STARGIFTS"), .error("FIXTURE_REJECTED"), .value(giftPaymentForm(id: 61, currency: "XTR", amount: 14)), .value(giftPaymentForm(id: 62, currency: "XTR", amount: 15))])
            engine.enqueue(send, [.value(wireWords(0x4e5f810d) + giftUpdates()), .error("FIXTURE_REJECTED")])

            XCTAssertTrue(try terminal(_internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: PeerId(99))))
            XCTAssertTrue(try terminal(_internal_transferStarGift(account: account, prepaid: true, reference: .peer(peerId: PeerId(99), id: 9), peerId: peer)))
            XCTAssertTrue(engine.payloads(transfer).isEmpty)
            XCTAssertTrue(try terminal(_internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: peer)))
            XCTAssertEqual(try failureName(_internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: peer)), "disallowedStarGift")
            XCTAssertEqual(try failureName(_internal_transferStarGift(account: account, prepaid: true, reference: reference, peerId: peer)), "generic")
            XCTAssertTrue(try terminal(_internal_transferStarGift(account: account, prepaid: false, reference: reference, peerId: peer)))
            XCTAssertEqual(try failureName(_internal_transferStarGift(account: account, prepaid: false, reference: reference, peerId: peer)), "disallowedStarGift")
            XCTAssertEqual(try failureName(_internal_transferStarGift(account: account, prepaid: false, reference: reference, peerId: peer)), "generic")
            XCTAssertTrue(try terminal(_internal_transferStarGift(account: account, prepaid: false, reference: reference, peerId: peer)))
            XCTAssertEqual(try failureName(_internal_transferStarGift(account: account, prepaid: false, reference: reference, peerId: peer)), "generic")

            let invoice = wireWords(0x4a5f5bd9) + giftBySlug("gift") + giftInputPeer(41)
            let expectedTransfer: [Data] = Array(repeating: wireWords(0x7f18176a) + giftBySlug("gift") + giftInputPeer(41), count: 4)
            let expectedForm: [Data] = Array(repeating: wireWords(0x37148dbb, 0) + invoice, count: 5)
            let expectedSend: [Data] = [wireWords(0x7998c914) + wireLong(61) + invoice, wireWords(0x7998c914) + wireLong(62) + invoice]
            XCTAssertEqual(engine.payloads(transfer), expectedTransfer)
            XCTAssertEqual(engine.payloads(form), expectedForm)
            XCTAssertEqual(engine.payloads(send), expectedSend)
        }
    }

    func testBuyRejectsPriceIncreaseInEitherCurrencyAndMapsCheckoutErrors() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let form = "payments.getPaymentForm"
            let send = "payments.sendStarsForm"
            let peer = PeerId(41)
            let slug = "fixture"
            engine.enqueue(form, [
                .value(giftPaymentForm(id: 61, currency: "XTR", amount: 101)), .value(giftPaymentForm(id: 62, currency: "TON", amount: 201)),
                .error("STARGIFT_RESELL_TOO_EARLY_120"), .error("STARGIFT_RESELL_TOO_EARLY_bad"),
                .value(giftPaymentForm(id: 63, currency: "TON", amount: 200)), .value(giftPaymentForm(id: 64, currency: "XTR", amount: 90)),
                .value(giftPaymentForm(id: 65, currency: "XTR", amount: 91))
            ])
            engine.enqueue(send, [.rpcError(406, "FIXTURE_SALE_LOCKED"), .error("PAYMENT_FAILED"), .value(wireWords(0x4e5f810d) + giftUpdates())])

            let text = "Gift"
            let entities: [MessageTextEntity] = [.init(range: 0..<4, type: .Bold)]
            let changedStars = try outcome(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: currency(100, .stars), hideName: false, text: text, entities: entities))
            let changedTon = try outcome(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: currency(200, .ton)))
            guard case let .failure(.priceChanged(stars)) = changedStars, case let .failure(.priceChanged(ton)) = changedTon else {
                return XCTFail("Expected exact replacement prices")
            }
            XCTAssertEqual(stars, currency(101, .stars))
            XCTAssertEqual(ton, currency(201, .ton))
            XCTAssertTrue(engine.payloads(send).isEmpty)
            XCTAssertEqual(try failureName(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: nil)), "starGiftResellTooEarly(120)")
            XCTAssertEqual(try failureName(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: nil)), "generic")
            guard case .failure(.serverProvided("FIXTURE_SALE_LOCKED")) = try outcome(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: currency(200, .ton))) else {
                return XCTFail("Expected the server-provided purchase failure")
            }
            XCTAssertEqual(try failureName(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: currency(100, .stars))), "generic")
            XCTAssertTrue(try terminal(_internal_buyStarGift(account: account, slug: slug, peerId: peer, price: nil)))

            let starInvoice = wireWords(0xe9b0c658, 0) + giftString(slug) + giftInputPeer(41)
            let tonInvoice = wireWords(0xe9b0c658, 1) + giftString(slug) + giftInputPeer(41)
            let named = wireWords(0xe9b0c658, 6) + giftString(slug) + giftInputPeer(41) + giftText(text, entities: [wireWords(0xbd610bc9, 0, 4)])
            let prefix = wireWords(0x37148dbb, 0)
            let expectedForm: [Data] = [prefix + named, prefix + tonInvoice, prefix + starInvoice, prefix + starInvoice, prefix + tonInvoice, prefix + starInvoice, prefix + starInvoice]
            let expectedSend: [Data] = [
                wireWords(0x7998c914) + wireLong(63) + tonInvoice,
                wireWords(0x7998c914) + wireLong(64) + starInvoice,
                wireWords(0x7998c914) + wireLong(65) + starInvoice
            ]
            XCTAssertEqual(engine.payloads(form), expectedForm)
            XCTAssertEqual(engine.payloads(send), expectedSend)
        }
    }

    func testCraftFiltersReferencesAndMapsItsOwnErrorsAndResult() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.craftStarGift"
            let missing = StarGiftReference.peer(peerId: PeerId(99), id: 7)
            let references: [StarGiftReference] = [missing, .slug(slug: "fixture"), .peer(peerId: PeerId(41), id: 71)]
            XCTAssertEqual(try failureName(_internal_craftStarGift(account: account, references: [missing])), "generic")
            XCTAssertTrue(engine.payloads(method).isEmpty)
            engine.enqueue(method, [
                .error("STARGIFT_CRAFT_TOO_EARLY_19"), .error("STARGIFT_CRAFT_TOO_EARLY_bad"), .error("STARGIFT_CRAFT_UNAVAILABLE"),
                .value(giftUpdates()), .value(giftUpdates([uniqueGiftUpdate(messageId: 71, savedId: 801, crafted: true)]))
            ])
            for error in ["tooEarly(19)", "generic", "unavailable", "craftFailed"] {
                XCTAssertEqual(try failureName(_internal_craftStarGift(account: account, references: references)), error)
            }
            let result = try value(_internal_craftStarGift(account: account, references: references))
            XCTAssertEqual(result.reference, .peer(peerId: PeerId(41), id: 801))
            assertGiftUpdate(result)
            let expected: [Data] = Array(repeating: wireWords(0xb0f9684f) + wireVector([giftBySlug("fixture"), giftByPeer(41, 71)]), count: 5)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testPaidAndFreeUpgradeReturnGiftsAndRecoverAlreadyUpgraded() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let direct = "payments.upgradeStarGift"
            let send = "payments.sendStarsForm"
            let saved = "payments.getSavedStarGift"
            let reference = StarGiftReference.peer(peerId: PeerId(41), id: 81)
            engine.enqueue(direct, [
                .value(giftUpdates([uniqueGiftUpdate(messageId: 70, crafted: false)])), .error("STARGIFT_ALREADY_UPGRADED"),
                .value(giftUpdates()), .error("FIXTURE_REJECTED")
            ])
            engine.enqueue(send, [
                .value(wireWords(0x4e5f810d) + giftUpdates([uniqueGiftUpdate(messageId: 72, savedId: 803, crafted: false)])),
                .value(wireWords(0x4e5f810d) + giftUpdates()), .error("STARGIFT_ALREADY_UPGRADED"), .error("PAYMENT_FAILED")
            ])
            let entries = wireVector([savedGiftWire(giftGenericWire(), savedId: 805), savedGiftWire(giftUniqueWire(), savedId: 806)])
            engine.enqueue(saved, [
                .value(wireWords(0x95f389b1, 0, 2) + entries + wireVector([]) + wireVector([])), .error("FIXTURE_REJECTED")
            ])

            let free = try value(_internal_upgradeStarGift(account: account, formId: nil, reference: reference, keepOriginalInfo: true))
            XCTAssertEqual(free.reference, .message(messageId: MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 70)))
            assertGiftUpdate(free)
            let recovered = try value(_internal_upgradeStarGift(account: account, formId: nil, reference: reference, keepOriginalInfo: false))
            XCTAssertEqual(recovered.reference, .peer(peerId: PeerId(41), id: 806))
            XCTAssertEqual(recovered.fromPeer?.id, PeerId(41))
            XCTAssertEqual(recovered.date, 7201)
            XCTAssertEqual(recovered.text, "Stored")
            XCTAssertEqual(recovered.gift.title, "Unique Fixture")
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: nil, reference: reference, keepOriginalInfo: false)), "generic")
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: nil, reference: reference, keepOriginalInfo: false)), "generic")
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: nil, reference: .peer(peerId: PeerId(99), id: 81), keepOriginalInfo: false)), "generic")

            let paid = try value(_internal_upgradeStarGift(account: account, formId: 61, reference: reference, keepOriginalInfo: true))
            XCTAssertEqual(paid.reference, .peer(peerId: PeerId(41), id: 803))
            assertGiftUpdate(paid)
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: 62, reference: reference, keepOriginalInfo: false)), "generic")
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: 63, reference: reference, keepOriginalInfo: false)), "alreadyUpgraded")
            XCTAssertEqual(try failureName(_internal_upgradeStarGift(account: account, formId: 64, reference: reference, keepOriginalInfo: false)), "generic")

            let savedReference = giftByPeer(41, 81)
            let expectedDirect: [Data] = [wireWords(0xaed6e4f5, 1) + savedReference] + Array(repeating: wireWords(0xaed6e4f5, 0) + savedReference, count: 3)
            let expectedSend: [Data] = [
                wireWords(0x7998c914) + wireLong(61) + wireWords(0x4d818d5d, 1) + savedReference,
                wireWords(0x7998c914) + wireLong(62) + wireWords(0x4d818d5d, 0) + savedReference,
                wireWords(0x7998c914) + wireLong(63) + wireWords(0x4d818d5d, 0) + savedReference,
                wireWords(0x7998c914) + wireLong(64) + wireWords(0x4d818d5d, 0) + savedReference
            ]
            let expectedSaved: [Data] = Array(repeating: wireWords(0xb455a106) + wireVector([savedReference]), count: 2)
            XCTAssertEqual(engine.payloads(direct), expectedDirect)
            XCTAssertEqual(engine.payloads(send), expectedSend)
            XCTAssertEqual(engine.payloads(saved), expectedSaved)
        }
    }

    private func assertGiftUpdate(_ gift: ProfileGiftsContext.State.StarGift, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(gift.gift.giftId, 21, file: file, line: line)
        XCTAssertEqual(gift.gift.title, "Unique Fixture", file: file, line: line)
        XCTAssertEqual(gift.date, 7200, file: file, line: line)
        XCTAssertEqual(gift.text, "Result", file: file, line: line)
        XCTAssertEqual(gift.entities, [.init(range: 0..<6, type: .Bold)], file: file, line: line)
        XCTAssertTrue(gift.nameHidden, file: file, line: line)
        XCTAssertTrue(gift.savedToProfile, file: file, line: line)
        XCTAssertEqual(gift.canExportDate, 31, file: file, line: line)
        XCTAssertEqual(gift.transferStars, 32, file: file, line: line)
        XCTAssertEqual(gift.canTransferDate, 33, file: file, line: line)
        XCTAssertEqual(gift.canResaleDate, 34, file: file, line: line)
        XCTAssertEqual(gift.dropOriginalDetailsStars, 35, file: file, line: line)
        XCTAssertEqual(gift.canCraftAt, 36, file: file, line: line)
        XCTAssertFalse(gift.isRefunded, file: file, line: line)
    }

    private enum Outcome<Value, Failure> {
        case value(Value)
        case failure(Failure)
        case completed
    }

    private func outcome<T, E>(_ signal: Signal<T, E>) throws -> Outcome<T, E> {
        let arrived = expectation(description: "Gift request returned")
        let result = Atomic<Outcome<T, E>?>(value: nil)
        func record(_ reply: Outcome<T, E>) {
            let previous = result.swap(reply)
            if previous == nil { arrived.fulfill() }
        }
        let subscription = (signal |> take(1)).start(next: { record(.value($0)) }, error: { record(.failure($0)) }, completed: {
            if result.with({ $0 == nil }) { record(.completed) }
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return try XCTUnwrap(result.with { $0 })
    }

    private func value<T, E>(_ signal: Signal<T, E>) throws -> T {
        let response = try outcome(signal)
        if case let .value(value) = response { return value }
        XCTFail("Expected value, got \(response)")
        throw NSError(domain: "GiftNetworkContracts", code: 1)
    }

    private func failureName<T, E>(_ signal: Signal<T, E>) throws -> String {
        let response = try outcome(signal)
        if case let .failure(error) = response { return String(describing: error) }
        XCTFail("Expected failure, got \(response)")
        return "unexpectedSuccess"
    }

    private func values<T>(_ signal: Signal<T, NoError>) throws -> [T] {
        let emitted = Atomic<[T]>(value: [])
        XCTAssertTrue(try terminal(signal |> beforeNext { value in _ = emitted.modify { $0 + [value] } }))
        return emitted.with { $0 }
    }

    private func giftCount(_ account: Account, peer: PeerId) throws -> Int32? {
        try first(account.postbox.transaction { ($0.getPeerCachedData(peerId: peer) as? CachedUserData)?.starGiftsCount })
    }

    private func currency(_ value: Int64, nanos: Int32 = 0, _ currency: CurrencyAmount.Currency) -> CurrencyAmount {
        CurrencyAmount(amount: StarsAmount(value: value, nanos: nanos), currency: currency)
    }
}
