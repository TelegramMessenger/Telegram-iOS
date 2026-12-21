import XCTest
@testable import GiftMarketModel

final class GiftMarketModelTests: XCTestCase {
    func testCollectionsDefaultIsAll() {
        let s = GiftMarketCollectionSelection(limit: 5)
        XCTAssertTrue(s.isAll)
        XCTAssertTrue(s.isSelected(42))
        XCTAssertEqual(s.giftIds, [])
    }

    func testTapWhileAllSelectsOnlyThat() {
        var s = GiftMarketCollectionSelection(limit: 5)
        XCTAssertEqual(s.toggle(7), .applied)
        XCTAssertEqual(s.giftIds, [7])
        XCTAssertFalse(s.isSelected(8))
    }

    func testDeselectLastReturnsToAll() {
        var s = GiftMarketCollectionSelection(limit: 5)
        _ = s.toggle(7)
        _ = s.toggle(7)
        XCTAssertTrue(s.isAll)
    }

    func testLimitReached() {
        var s = GiftMarketCollectionSelection(limit: 5)
        for id in 1...5 {
            _ = s.toggle(Int64(id))
        }
        XCTAssertEqual(s.toggle(6), .limitReached)
        XCTAssertEqual(s.giftIds, [1, 2, 3, 4, 5])
    }

    func testCollectionsReset() {
        var s = GiftMarketCollectionSelection(limit: 5)
        _ = s.toggle(1)
        s.reset()
        XCTAssertTrue(s.isAll)
    }

    func testAttributeToggleAndReset() {
        var s = GiftMarketAttributeSelection<Int>()
        s.toggle(1)
        s.toggle(2)
        s.toggle(1)
        XCTAssertEqual(s.selected, [2])
        s.reset()
        XCTAssertTrue(s.isEmpty)
    }

    func testReconcileDropsUnavailable() {
        XCTAssertEqual(giftMarketReconciledFilters([1, 2, 3], available: [3, 1]), [1, 3])
    }

    func testRecentMovesToFrontAndDedupes() {
        var r = GiftMarketRecentSearches()
        r.record(.text("dog"))
        r.record(.collection(5))
        r.record(.text("Dog "))
        XCTAssertEqual(r.entries, [.text("Dog"), .collection(5)])
    }

    func testRecentIgnoresEmptyText() {
        var r = GiftMarketRecentSearches()
        r.record(.text("  "))
        XCTAssertEqual(r.entries, [])
    }

    func testRecentCap() {
        var r = GiftMarketRecentSearches()
        for i in 0 ..< 12 {
            r.record(.collection(Int64(i)))
        }
        XCTAssertEqual(r.entries.count, 10)
        XCTAssertEqual(r.entries.first, .collection(11))
    }

    func testRecentMatchingPrefix() {
        let r = GiftMarketRecentSearches(entries: [.collection(1), .text("plush toy"), .collection(2)])
        let m = r.matching(prefix: "Plu", collectionTitle: { $0 == 1 ? "Plush Pepe" : "Heart Locket" })
        XCTAssertEqual(m, [.collection(1), .text("plush toy")])
        XCTAssertEqual(r.matching(prefix: "pepe", collectionTitle: { $0 == 1 ? "Plush Pepe" : "Heart Locket" }), [.collection(1)])
        XCTAssertEqual(r.matching(prefix: "", collectionTitle: { _ in nil }).count, 3)
    }

    func testRecentCodableRoundTrip() throws {
        let r = GiftMarketRecentSearches(entries: [.collection(1), .text("dog")])
        let data = try JSONEncoder().encode(r)
        XCTAssertEqual(try JSONDecoder().decode(GiftMarketRecentSearches.self, from: data), r)
    }

    // Postbox's adapted encoder has no nested keyed containers, which synthesized enum Codable uses: every entry
    // must encode as one flat object of scalars.
    func testRecentEntriesEncodeFlat() throws {
        let r = GiftMarketRecentSearches(entries: [.collection(1), .text("dog")])
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any]
        let entries = try XCTUnwrap(object?["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 2)
        for entry in entries {
            for (_, value) in entry {
                XCTAssertFalse(value is [String: Any] || value is [Any], "nested value in \(entry)")
            }
        }
    }

    // tg://gifts (Task 9)

    func testLinkEmpty() {
        let link = GiftMarketLink(parameters: [:])
        XCTAssertEqual(link.collectionNames, [])
        XCTAssertEqual(link.modelIds, [])
        XCTAssertEqual(link.backdropIds, [])
        XCTAssertEqual(link.symbolIds, [])
        XCTAssertNil(link.sorting)
        XCTAssertNil(link.starsOnly)
        XCTAssertNil(link.query)
    }

    func testLinkCollectionsResolveByNameIgnoringCaseAndSpaces() {
        let link = GiftMarketLink(parameters: ["collection": "PlushPepe,heart locket,Unknown,plush-pepe"])
        let catalog: [(id: Int64, title: String)] = [(1, "Plush Pepe"), (2, "Heart Locket"), (3, "Durov's Cap")]
        XCTAssertEqual(link.collectionIds(catalog: catalog, limit: 10), [1, 2])
        XCTAssertEqual(GiftMarketLink(parameters: ["collection": "DurovsCap"]).collectionIds(catalog: catalog, limit: 10), [3])
    }

    func testLinkCollectionsWithUnderscoresForSpaces() {
        let catalog: [(id: Int64, title: String)] = [(1, "Plush Pepe"), (2, "Heart Locket"), (3, "Durov's Cap")]
        let link = GiftMarketLink(parameters: ["collection": "Plush_Pepe,Durovs_Cap,heart_locket"])
        XCTAssertEqual(link.collectionIds(catalog: catalog, limit: 10), [1, 3, 2])
    }

    func testLinkCollectionsKeepTheLimit() {
        let link = GiftMarketLink(parameters: ["collection": "PlushPepe,HeartLocket"])
        XCTAssertEqual(link.collectionIds(catalog: [(1, "Plush Pepe"), (2, "Heart Locket")], limit: 1), [1])
    }

    func testLinkIdListsDropWhatIsNotANumber() {
        let link = GiftMarketLink(parameters: ["model": "12,abc,34", "backdrop": "7, 9", "symbol": "5"])
        XCTAssertEqual(link.modelIds, [12, 34])
        XCTAssertEqual(link.backdropIds, [7, 9])
        XCTAssertEqual(link.symbolIds, [5])
    }

    func testLinkModelsOnlyWithOneCollection() {
        let link = GiftMarketLink(parameters: ["model": "12"])
        XCTAssertEqual(link.effectiveModelIds(collectionCount: 1), [12])
        XCTAssertEqual(link.effectiveModelIds(collectionCount: 0), [])
        XCTAssertEqual(link.effectiveModelIds(collectionCount: 2), [])
    }

    func testLinkSortCurrencyAndQuery() {
        XCTAssertEqual(GiftMarketLink(parameters: ["sort": "date"]).sorting, .date)
        XCTAssertEqual(GiftMarketLink(parameters: ["sort": "price_asc"]).sorting, .priceAscending)
        XCTAssertEqual(GiftMarketLink(parameters: ["sort": "price_desc"]).sorting, .priceDescending)
        XCTAssertEqual(GiftMarketLink(parameters: ["sort": "number"]).sorting, .number)
        XCTAssertNil(GiftMarketLink(parameters: ["sort": "bogus"]).sorting)
        XCTAssertEqual(GiftMarketLink(parameters: ["currency": "stars"]).starsOnly, true)
        XCTAssertEqual(GiftMarketLink(parameters: ["currency": "all"]).starsOnly, false)
        XCTAssertNil(GiftMarketLink(parameters: ["currency": "ton"]).starsOnly)
        XCTAssertEqual(GiftMarketLink(parameters: ["q": "  dog "]).query, "dog")
        XCTAssertNil(GiftMarketLink(parameters: ["q": "  "]).query)
    }

    func testLinkAttributeNamesAreKeptApartFromIds() {
        let link = GiftMarketLink(parameters: ["model": "12,Green_Light", "backdrop": "Black,7", "symbol": "Mushroom"])
        XCTAssertEqual(link.modelIds, [12])
        XCTAssertEqual(link.backdropIds, [7])
        XCTAssertEqual(link.symbolIds, [])
        XCTAssertEqual(link.modelNames, ["Green_Light"])
        XCTAssertEqual(link.backdropNames, ["Black"])
        XCTAssertEqual(link.symbolNames, ["Mushroom"])
        XCTAssertTrue(link.hasAttributeNames)
        XCTAssertFalse(GiftMarketLink(parameters: ["backdrop": "7"]).hasAttributeNames)
    }

    func testLinkAttributeNamesResolveAgainstTheOfferedAttributes() {
        let link = GiftMarketLink(parameters: ["model": "green_light,Unknown", "backdrop": "Black,7", "symbol": "mushroom,99"])
        let resolved = link.resolveAttributes(
            collectionCount: 1,
            models: [(id: 100, name: "Green Light"), (id: 101, name: "Blue")],
            backdrops: [(id: 7, name: "Pistachio"), (id: 3, name: "Black")],
            symbols: [(id: 200, name: "Mushroom")]
        )
        XCTAssertEqual(resolved.modelIds, [100])
        XCTAssertEqual(resolved.backdropIds, [3, 7])
        XCTAssertEqual(resolved.symbolIds, [200])
    }

    func testLinkResolvedModelsOnlyWithOneCollection() {
        let link = GiftMarketLink(parameters: ["model": "Green_Light", "backdrop": "Black"])
        let resolved = link.resolveAttributes(collectionCount: 2, models: [(id: 100, name: "Green Light")], backdrops: [(id: 3, name: "Black")], symbols: [])
        XCTAssertEqual(resolved.modelIds, [])
        XCTAssertEqual(resolved.backdropIds, [3])
    }

    func testLinkUrlEmpty() {
        XCTAssertEqual(GiftMarketLink.makeUrl(collections: [], models: [], backdrops: [], symbols: [], sorting: .date, starsOnly: false, query: nil), "tg://gifts")
    }

    func testLinkUrlRoundTrips() {
        let url = GiftMarketLink.makeUrl(collections: ["Snoop Dogg", "Durov's Cap"], models: ["Green Light"], backdrops: ["Black"], symbols: [], sorting: .priceAscending, starsOnly: true, query: "big dog")
        XCTAssertEqual(url, "tg://gifts?collection=Snoop_Dogg,Durovs_Cap&model=Green_Light&backdrop=Black&sort=price_asc&currency=stars&q=big%20dog")

        var parameters: [String: String] = [:]
        for item in URLComponents(string: url)?.queryItems ?? [] {
            parameters[item.name] = item.value
        }
        let link = GiftMarketLink(parameters: parameters)
        XCTAssertEqual(link.collectionIds(catalog: [(1, "Snoop Dogg"), (2, "Durov's Cap")], limit: 10), [1, 2])
        XCTAssertEqual(link.modelNames, ["Green_Light"])
        XCTAssertEqual(link.backdropNames, ["Black"])
        XCTAssertEqual(link.sorting, .priceAscending)
        XCTAssertEqual(link.starsOnly, true)
        XCTAssertEqual(link.query, "big dog")
    }
}
