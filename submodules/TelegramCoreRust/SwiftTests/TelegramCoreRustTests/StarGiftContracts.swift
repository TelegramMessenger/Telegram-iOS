import XCTest
import Postbox
@testable import TelegramCore

final class StarGiftContracts: XCTestCase {
    private typealias UniqueGift = StarGift.UniqueGift
    private typealias Attribute = UniqueGift.Attribute

    func testCurrentUniqueGiftUsesPreferredOwnerPriceAndFeeFields() throws {
        let gift = try decode(UniqueGift.self, #"{"id":9007199254740993,"giftId":270,"title":"Paper Star","number":4,"slug":"paper-4","ownerPeerId":4294967338,"ownerAddress":"ignored-address","ownerName":"ignored-name","attributes":[],"availability":{"issued":4,"total":16},"giftAddress":"fixture-address","resellStars":6,"resellAmounts":[{"a":{"value":71,"nanos":9},"c":0},{"a":{"value":5000000012,"nanos":0},"c":1}],"resellForTonOnly":true,"valueAmount":17,"valueCurrency":"USD","valueUsdAmount":25,"valueWeekAgoUsdAmount":21,"themePeerId":41,"hostPeerId":42,"minOfferStars":8,"minOfferNanotons":9,"feeBps":0,"resaleFeeBasisPoints":500,"craftChancePermille":2,"flags":12}"#)

        XCTAssertEqual(gift.id, 9_007_199_254_740_993)
        XCTAssertEqual(gift.giftId, 270)
        XCTAssertEqual(gift.availability, .init(issued: 4, total: 16))
        XCTAssertEqual(gift.owner?.peerId?.toInt64(), 4_294_967_338)
        XCTAssertEqual(gift.resellAmounts, [price(71, nanos: 9, currency: .stars), price(5_000_000_012, currency: .ton)])
        XCTAssertTrue(gift.resellForTonOnly)
        XCTAssertEqual(gift.feeBps, 0)
        XCTAssertFalse(gift.isMySale)
        XCTAssertTrue(gift.usesOnchainSale)
        XCTAssertTrue(gift.isListedOnchain)
        XCTAssertTrue(gift.canChangeOnchainSalePrice)
        let encoded = try jsonFields(gift)
        XCTAssertEqual((encoded["ownerPeerId"] as? NSNumber)?.int64Value, 4_294_967_338)
        XCTAssertNil(encoded["ownerAddress"])
        XCTAssertNil(encoded["ownerName"])
        XCTAssertNil(encoded["resellStars"])
        XCTAssertNil(encoded["resaleFeeBasisPoints"])
        XCTAssertEqual((encoded["feeBps"] as? NSNumber)?.int32Value, 0)

        let boxed = StarGift.unique(gift)
        let bytes = postbox(boxed)
        let fields = decoder(bytes)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("type"), 1)
        XCTAssertEqual(StarGift(decoder: decoder(bytes)), boxed)
        let raw = decoder(postbox(gift))
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("id"), 9_007_199_254_740_993)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("valueAmount"), 17)
        XCTAssertEqual(raw.decodeOptionalStringForKey("valueCurrency"), "USD")
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("valueUsdAmount"), 25)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("valueWeekAgoUsdAmount"), 21)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("themePeerId"), 41)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("hostPeerId"), 42)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("minOfferStars"), 8)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("minOfferNanotons"), 9)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("craftChancePermille"), 2)
    }

    func testLegacyResalePriceAndFeeMigrateThroughBothCodecs() throws {
        let legacyJSON = try decode(UniqueGift.self, #"{"id":7,"giftId":5,"title":"Ink","number":2,"ownerAddress":"old-wallet","ownerName":"ignored-name","attributes":[],"availability":{"issued":2,"total":9},"resellStars":9007199254740993,"resaleFeeBasisPoints":375}"#)
        XCTAssertEqual(legacyJSON.slug, "")
        XCTAssertEqual(legacyJSON.owner, .address("old-wallet"))
        XCTAssertNil(legacyJSON.owner?.peerId)
        XCTAssertEqual(legacyJSON.resellAmounts, [price(9_007_199_254_740_993, currency: .stars)])
        XCTAssertEqual(legacyJSON.feeBps, 375)
        XCTAssertFalse(legacyJSON.resellForTonOnly)
        XCTAssertFalse(legacyJSON.isListedOnchain)

        let stored = PostboxEncoder()
        stored.encodeObject(UniqueGift.Availability(issued: 2, total: 9), forKey: "availability")
        stored.encodeString("Ada", forKey: "ownerName")
        stored.encodeInt64(9_007_199_254_740_993, forKey: "resellStars")
        stored.encodeInt32(375, forKey: "resaleFeeBasisPoints")
        let legacy = UniqueGift(decoder: decoder(stored.makeData()))
        XCTAssertEqual(legacy.owner, .name("Ada"))
        XCTAssertEqual(legacy.resellAmounts, [price(9_007_199_254_740_993, currency: .stars)])
        XCTAssertEqual(legacy.feeBps, 375)
        let raw = decoder(postbox(legacy))
        XCTAssertEqual(raw.decodeOptionalStringForKey("ownerName"), "Ada")
        XCTAssertEqual(raw.decodeCodable([CurrencyAmount].self, forKey: "resellAmounts"), [price(9_007_199_254_740_993, currency: .stars)])
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("feeBps"), 375)
        XCTAssertFalse(raw.containsKey("resellStars"))
        XCTAssertFalse(raw.containsKey("resaleFeeBasisPoints"))
    }

    func testSaleFlagsRequirePositiveTonAndDistinguishFixedFromAuction() throws {
        let gift = try decode(UniqueGift.self, #"{"id":7,"giftId":5,"title":"Ink","number":2,"attributes":[],"availability":{"issued":2,"total":9},"giftAddress":"already-minted","resellStars":7}"#)
        let priced = gift.withResellAmounts([price(11, currency: .ton)])
        XCTAssertFalse(priced.isListedOnchain)
        XCTAssertFalse(priced.canChangeOnchainSalePrice)
        let ownSale = priced.withFlags(.isMySale)
        XCTAssertTrue(ownSale.isMySale)
        XCTAssertTrue(ownSale.isListedOnchain)
        XCTAssertTrue(ownSale.canChangeOnchainSalePrice)
        let auction = priced.withFlags([.isMySale, .isOnchainSale])
        XCTAssertTrue(auction.isListedOnchain)
        XCTAssertFalse(auction.canChangeOnchainSalePrice)
        XCTAssertTrue(auction.withFlags([.isOnchainSale, .isFixedSale]).canChangeOnchainSalePrice)
        for amounts in [nil, [], [price(0, currency: .ton)], [price(-1, currency: .ton)], [price(20, currency: .stars)]] as [[CurrencyAmount]?] {
            let notListed = ownSale.withResellAmounts(amounts)
            XCTAssertTrue(notListed.usesOnchainSale)
            XCTAssertFalse(notListed.isListedOnchain)
            XCTAssertFalse(notListed.canChangeOnchainSalePrice)
        }
        XCTAssertEqual(ownSale.withOwner(.peerId(PeerId(16))).owner?.peerId, PeerId(16))
        XCTAssertEqual(ownSale.withHostPeerId(PeerId(17)).hostPeerId, PeerId(17))
        XCTAssertEqual(ownSale.withThemePeerId(PeerId(18)).themePeerId, PeerId(18))
        XCTAssertEqual(ownSale.withCraftChancePermille(21).craftChancePermille, 21)
        XCTAssertTrue(ownSale.withResellForTonOnly(true).resellForTonOnly)
        XCTAssertNil(ownSale.owner)
        XCTAssertEqual(ownSale.resellAmounts, [price(11, currency: .ton)])
    }

    func testGenericGiftReadsTheOldUnwrappedPostboxRecord() throws {
        initializeAccountManagement()
        let file = giftFile(55)
        let legacy = PostboxEncoder()
        legacy.encodeInt64(9_007_199_254_740_993, forKey: "id")
        legacy.encodeObject(file, forKey: "file")
        legacy.encodeInt64(81, forKey: "price")
        let boxed = StarGift(decoder: decoder(legacy.makeData()))
        guard case let .generic(gift) = boxed else { return XCTFail("Expected generic gift") }
        XCTAssertEqual(boxed.giftId, 9_007_199_254_740_993)
        XCTAssertEqual(boxed.title, "")
        XCTAssertEqual(gift.file.fileId.id, 55)
        XCTAssertEqual(gift.price, 81)
        XCTAssertEqual(gift.convertStars, 0)
        XCTAssertEqual(gift.flags.rawValue, 0)
        XCTAssertNil(gift.availability)
        XCTAssertNil(gift.auctionSlug)
        XCTAssertNil(gift.background)
        XCTAssertEqual(decoder(postbox(boxed)).decodeOptionalInt32ForKey("type"), 0)
        XCTAssertEqual(StarGift(decoder: decoder(postbox(boxed))), boxed)
        let json = try jsonFields(boxed)
        XCTAssertEqual(json["type"] as? Int32, 0)
        XCTAssertEqual(try JSONDecoder().decode(StarGift.self, from: JSONEncoder().encode(boxed)), boxed)
        XCTAssertThrowsError(try decode(StarGift.self, #"{"type":8}"#))
    }

    func testAvailabilityKeepsLegacyJSONAbsenceAndPostboxZeroDistinct() throws {
        typealias Availability = StarGift.Gift.Availability
        let legacy = try decode(Availability.self, #"{"remains":2,"total":7,"resale":"invalid"}"#)
        XCTAssertEqual(legacy.remains, 2)
        XCTAssertEqual(legacy.total, 7)
        XCTAssertEqual(legacy.resale, 0)
        XCTAssertNil(legacy.minResaleStars)
        let bytes = postbox(legacy)
        XCTAssertTrue(decoder(bytes).decodeNilForKey("minResaleStars"))
        XCTAssertEqual(Availability(decoder: decoder(bytes)).minResaleStars, 0)
        XCTAssertNil(try jsonFields(legacy)["minResaleStars"])
        let current = Availability(remains: 3, total: 9, resale: 9_007_199_254_740_993, minResaleStars: Int64.max)
        let raw = decoder(postbox(current))
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("remains"), 3)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("total"), 9)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("resale"), 9_007_199_254_740_993)
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("minResaleStars"), Int64.max)
    }

    func testAttributeDiscriminantsAndRarityWidthsWithRealCodecs() throws {
        initializeAccountManagement()
        let file = giftFile(55)
        let attributes: [(Attribute, Int32, Int32)] = [
            (.model(name: "Paper", file: file, rarity: .rare, crafted: true), 0, 1),
            (.pattern(name: "Lines", file: file, rarity: .epic), 1, 2),
            (.backdrop(name: "Ink", id: 4, innerColor: -1, outerColor: 2, patternColor: 3, textColor: 4, rarity: .legendary), 2, 3),
            (.backdrop(name: "Night", id: 6, innerColor: 1, outerColor: 2, patternColor: 3, textColor: 4, rarity: .uncommon), 2, 4),
            (.backdrop(name: "Old", id: 0, innerColor: 1, outerColor: 2, patternColor: 3, textColor: 4, rarity: .permille(97)), 2, 0)
        ]
        for (attribute, tag, rarity) in attributes {
            let encoded = try jsonFields(attribute)
            XCTAssertEqual(encoded["type"] as? Int32, tag)
            XCTAssertEqual(encoded["rarityType"] as? Int32, rarity)
            let bytes = postbox(attribute)
            let raw = decoder(bytes)
            XCTAssertEqual(raw.decodeOptionalInt32ForKey("type"), tag)
            XCTAssertEqual(raw.decodeOptionalInt32ForKey("rarityType"), rarity)
            XCTAssertEqual(raw.decodeOptionalInt32ForKey("rarity"), rarity == 0 ? 97 : nil)
            XCTAssertEqual(Attribute(decoder: decoder(bytes)), attribute)
            XCTAssertEqual(try JSONDecoder().decode(Attribute.self, from: JSONEncoder().encode(attribute)), attribute)
        }
        XCTAssertEqual(Attribute.Rarity.permille(97).permilleValue, 97)
        XCTAssertTrue(Attribute.Rarity.permille(97).isPermille)
        XCTAssertEqual(Attribute.Rarity.legendary.permilleValue, 0)
        XCTAssertFalse(Attribute.Rarity.legendary.isPermille)
        let old = try decode(Attribute.self, #"{"type":2,"name":"Old","innerColor":1,"outerColor":2,"patternColor":3,"textColor":4,"rarity":97}"#)
        XCTAssertEqual(old, attributes[4].0)
        XCTAssertThrowsError(try decode(Attribute.self, #"{"type":9}"#))
    }

    func testOriginalInfoStoresExplicitPostboxNilsAndJSONOmitsThem() throws {
        let info = Attribute.originalInfo(senderPeerId: nil, recipientPeerId: PeerId(42), date: 12, text: nil, entities: nil)
        let json = try jsonFields(info)
        XCTAssertEqual(json["type"] as? Int32, 3)
        XCTAssertEqual((json["recipientPeerId"] as? NSNumber)?.int64Value, 42)
        XCTAssertEqual(json["date"] as? Int32, 12)
        XCTAssertNil(json["sendPeerId"])
        XCTAssertNil(json["text"])
        XCTAssertNil(json["entities"])
        let raw = decoder(postbox(info))
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("type"), 3)
        XCTAssertTrue(raw.decodeNilForKey("sendPeerId"))
        XCTAssertEqual(raw.decodeOptionalInt64ForKey("recipientPeerId"), 42)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("date"), 12)
        XCTAssertTrue(raw.decodeNilForKey("text"))
        XCTAssertTrue(raw.decodeNilForKey("entities"))
    }

    func testGiftReferenceTagsAndExactIdentifiers() throws {
        let peer = PeerId(4_294_967_338)
        let variants: [(StarGiftReference, Int32, Set<String>)] = [
            (.message(messageId: MessageId(peerId: peer, namespace: 3, id: 52)), 0, ["type", "messageId"]),
            (.peer(peerId: peer, id: 9_007_199_254_740_993), 1, ["type", "peerId", "id"]),
            (.slug(slug: "paper-4"), 2, ["type", "slug"])
        ]
        for (variant, tag, keys) in variants {
            let fields = try jsonFields(variant)
            XCTAssertEqual(fields["type"] as? Int32, tag)
            XCTAssertEqual(Set(fields.keys), keys)
            XCTAssertEqual(try JSONDecoder().decode(StarGiftReference.self, from: JSONEncoder().encode(variant)), variant)
        }
        XCTAssertEqual((try jsonFields(variants[1].0)["id"] as? NSNumber)?.int64Value, 9_007_199_254_740_993)
        XCTAssertEqual(try decode(StarGiftReference.self, #"{"type":2,"slug":"paper-4"}"#), .slug(slug: "paper-4"))
        XCTAssertThrowsError(try decode(StarGiftReference.self, #"{"type":3,"slug":"paper-4"}"#))
    }

    private func price(_ value: Int64, nanos: Int32 = 0, currency: CurrencyAmount.Currency) -> CurrencyAmount {
        CurrencyAmount(amount: StarsAmount(value: value, nanos: nanos), currency: currency)
    }

    private func giftFile(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 800, attributes: [], alternativeRepresentations: [])
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func jsonFields<Value: Encodable>(_ value: Value) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func postbox(_ value: PostboxCoding) -> Data {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return encoder.makeData()
    }

    private func decoder(_ data: Data) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: data))
    }
}
