import XCTest
import Postbox
@testable import TelegramCore

final class AuctionContracts: XCTestCase {
    private typealias State = GiftAuctionContext.State

    func testAuctionReferenceChoosesIdAndSlugConstructors() {
        switch StarGiftAuctionReference.giftId(9_007_199_254_740_993).apiAuction {
        case let .inputStarGiftAuction(value): XCTAssertEqual(value.giftId, 9_007_199_254_740_993)
        default: XCTFail("Expected gift ID reference")
        }
        switch StarGiftAuctionReference.slug("gift-test-42").apiAuction {
        case let .inputStarGiftAuctionSlug(value): XCTAssertEqual(value.slug, "gift-test-42")
        default: XCTFail("Expected slug reference")
        }
    }

    func testOngoingAuctionMapsBidsRoundsAndKnownPeerOrder() throws {
        let first = user(20)
        let second = user(22)
        let auction = try XCTUnwrap(State.AuctionState(apiAuctionState: .starGiftAuctionState(.init(
            version: 17, startDate: 100, endDate: 900, minBidAmount: 9_007_199_254_740_993,
            bidLevels: [.auctionBidLevel(.init(pos: 1, amount: Int64.max, date: 201)), .auctionBidLevel(.init(pos: 8, amount: 37, date: 202))],
            topBidders: [22, 999, 20, 22], nextRoundAt: 330, lastGiftNum: 19, giftsLeft: 21,
            currentRound: 2, totalRounds: 5,
            rounds: [.starGiftAuctionRound(.init(num: 1, duration: 60)), .starGiftAuctionRoundExtendable(.init(num: 2, duration: 90, extendTop: 3, extendWindow: 11))]
        )), peers: [first.id: first, second.id: second]))

        let rounds: [State.Round] = [.generic(num: 1, duration: 60), .extendable(num: 2, duration: 90, extendTop: 3, extendWindow: 11)]
        XCTAssertEqual(auction, .ongoing(
            version: 17, startDate: 100, endDate: 900, minBidAmount: 9_007_199_254_740_993,
            bidLevels: [bid(1, Int64.max, 201), bid(8, 37, 202)],
            topBidders: [.user(second), .user(first), .user(second)], nextRoundDate: 330,
            giftsLeft: 21, currentRound: 2, totalRounds: 5, rounds: rounds, lastGiftNumber: 19
        ))
        XCTAssertEqual(rounds.map(\.num), [1, 2])
        XCTAssertEqual(rounds.map(\.duration), [60, 90])
        let state = makeState(auction, bid: 10, date: 100)
        XCTAssertEqual(state.startDate, 100)
        XCTAssertEqual(state.endDate, 900)
    }

    func testFinishedAndUnmodifiedAuctionResponsesStayDistinct() throws {
        let finished = try XCTUnwrap(State.AuctionState(apiAuctionState: .starGiftAuctionStateFinished(.init(
            flags: 3, startDate: 30, endDate: 70, averagePrice: 9_007_199_254_740_995,
            listedCount: 0, fragmentListedCount: 4, fragmentListedUrl: "https://example.invalid/gifts"
        )), peers: [:]))
        XCTAssertEqual(finished, .finished(startDate: 30, endDate: 70, averagePrice: 9_007_199_254_740_995, listedCount: 0, fragmentListedCount: 4, fragmentListedUrl: "https://example.invalid/gifts"))
        let state = makeState(finished, bid: Int64.max, date: 31)
        XCTAssertEqual(state.startDate, 30)
        XCTAssertEqual(state.endDate, 70)
        XCTAssertNil(state.getPlace(myBid: 77, myBidDate: 75))
        XCTAssertNil(state.place)

        let legacy = State.AuctionState(apiAuctionState: .starGiftAuctionStateFinished(.init(
            flags: 0, startDate: 3, endDate: 4, averagePrice: 0, listedCount: nil, fragmentListedCount: nil, fragmentListedUrl: nil
        )), peers: [:])
        XCTAssertEqual(legacy, .finished(startDate: 3, endDate: 4, averagePrice: 0, listedCount: nil, fragmentListedCount: nil, fragmentListedUrl: nil))
        XCTAssertNil(State.AuctionState(apiAuctionState: .starGiftAuctionStateNotModified, peers: [:]))
    }

    func testAuctionUserStateMapsReturnedBitAmountsAndPeerNamespace() {
        let active = State.MyState(apiAuctionUserState: .starGiftAuctionUserState(.init(
            flags: 3, bidAmount: 9_007_199_254_740_993, bidDate: 0, minBidAmount: Int64.max,
            bidPeer: .peerChannel(.init(channelId: 42)), acquiredCount: 2
        )))
        XCTAssertTrue(active.isReturned)
        XCTAssertEqual(active.bidAmount, 9_007_199_254_740_993)
        XCTAssertEqual(active.bidDate, 0)
        XCTAssertEqual(active.minBidAmount, Int64.max)
        XCTAssertEqual(active.bidPeerId, PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)))
        XCTAssertEqual(active.acquiredCount, 2)

        let absent = State.MyState(apiAuctionUserState: .starGiftAuctionUserState(.init(
            flags: 0, bidAmount: nil, bidDate: nil, minBidAmount: nil, bidPeer: nil, acquiredCount: 0
        )))
        XCTAssertFalse(absent.isReturned)
        XCTAssertNil(absent.bidAmount)
        XCTAssertNil(absent.bidDate)
        XCTAssertNil(absent.minBidAmount)
        XCTAssertNil(absent.bidPeerId)
        XCTAssertEqual(absent.acquiredCount, 0)
    }

    func testAuctionRankUsesExactAdjacentPositionsAndApproximateGaps() {
        let levels = [bid(1, 100, 100), bid(2, 90, 110), bid(9, 70, 120)]
        let state = makeState(ongoing(levels), bid: 95, date: 80)
        XCTAssertEqual(state.place, 2)
        assertPlace(state, proposed: 101, expected: 1, approximate: false)
        assertPlace(state, proposed: 95, expected: 2, approximate: false)
        assertPlace(state, proposed: 80, expected: 2, approximate: true)
        assertPlace(state, proposed: 60, expected: 9, approximate: true)
    }

    func testAuctionRankUsesStoredDateForEqualBids() {
        let auction = ongoing([bid(1, 100, 100), bid(2, 80, 110)])
        assertPlace(makeState(auction, bid: 100, date: 99), proposedDate: 900, expected: 1, approximate: false)
        assertPlace(makeState(auction, bid: 100, date: 100), expected: 1, approximate: false)
        assertPlace(makeState(auction, bid: 100, date: 101), proposedDate: 1, expected: 2, approximate: false)
    }

    func testAuctionRankHandlesMissingBidAndEmptyLevels() {
        let empty = makeState(ongoing([]), bid: nil, date: nil)
        XCTAssertNil(empty.place)
        assertPlace(empty, proposed: 0, expected: 1, approximate: false)
        let noStoredDate = makeState(ongoing([bid(1, 20, .max), bid(2, 15, .max)]), bid: 19, date: nil)
        assertPlace(noStoredDate, expected: 2, approximate: false)
    }

    func testCollectionApiMappingDistinguishesMissingEmptyAndValidIcons() throws {
        let absent = try XCTUnwrap(StarGiftCollection(apiStarGiftCollection: .starGiftCollection(.init(
            flags: 0, collectionId: 17, title: "Archive", icon: nil, giftsCount: 0, hash: Int64.min
        ))))
        XCTAssertEqual(absent.id, 17)
        XCTAssertEqual(absent.title, "Archive")
        XCTAssertNil(absent.icon)
        XCTAssertEqual(absent.count, 0)
        XCTAssertEqual(absent.hash, Int64.min)

        let empty = try XCTUnwrap(StarGiftCollection(apiStarGiftCollection: .starGiftCollection(.init(
            flags: 1, collectionId: 17, title: "Archive", icon: .documentEmpty(.init(id: 22)), giftsCount: 0, hash: Int64.min
        ))))
        XCTAssertEqual(empty, absent)

        let withIcon = try XCTUnwrap(StarGiftCollection(apiStarGiftCollection: .starGiftCollection(.init(
            flags: 1, collectionId: 18, title: "Current", icon: .document(.init(
                flags: 0, id: 9_007_199_254_740_993, accessHash: 65, fileReference: .init(data: Data([69, 103])),
                date: 7, mimeType: "image/png", size: 321, thumbs: nil, videoThumbs: nil, dcId: 4,
                attributes: [.documentAttributeFilename(.init(fileName: "fixture.png"))]
            )), giftsCount: 5, hash: Int64.max
        ))))
        XCTAssertEqual(withIcon.id, 18)
        XCTAssertEqual(withIcon.title, "Current")
        XCTAssertEqual(withIcon.count, 5)
        XCTAssertEqual(withIcon.hash, Int64.max)
        let icon = try XCTUnwrap(withIcon.icon)
        XCTAssertEqual(icon.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 9_007_199_254_740_993))
        XCTAssertEqual(icon.mimeType, "image/png")
        XCTAssertEqual(icon.size, 321)
        let resource = try XCTUnwrap(icon.resource as? CloudDocumentMediaResource)
        XCTAssertEqual(resource.datacenterId, 4)
        XCTAssertEqual(resource.fileId, 9_007_199_254_740_993)
        XCTAssertEqual(resource.accessHash, 65)
        XCTAssertEqual(resource.fileReference, Data([69, 103]))
        XCTAssertEqual(resource.fileName, "fixture.png")
    }

    func testCollectionLegacyJSONAndCurrentPostboxCachePreserveOrderAndValues() throws {
        initializeAccountManagement()
        let legacy = try JSONDecoder().decode(StarGiftCollection.self, from: Data(#"{"id":7,"title":"Archive","count":0,"hash":-9223372036854775808}"#.utf8))
        XCTAssertEqual(legacy.id, 7)
        XCTAssertEqual(legacy.title, "Archive")
        XCTAssertNil(legacy.icon)
        XCTAssertEqual(legacy.count, 0)
        XCTAssertEqual(legacy.hash, Int64.min)
        let absentIcon = try JSONDecoder().decode(StarGiftCollection.self, from: Data(#"{"id":7,"title":"Archive","icon":null,"count":0,"hash":-9223372036854775808}"#.utf8))
        XCTAssertEqual(absentIcon, legacy)
        XCTAssertThrowsError(try JSONDecoder().decode(StarGiftCollection.self, from: Data(#"{"id":7,"title":"Archive","count":0}"#.utf8)))

        let current = collection(id: 8, title: "Current", icon: file(13), count: 2, hash: 9_007_199_254_740_993)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["id", "title", "icon", "count", "hash"])
        XCTAssertEqual((json["id"] as? NSNumber)?.int32Value, 8)
        XCTAssertEqual(json["title"] as? String, "Current")
        XCTAssertEqual((json["count"] as? NSNumber)?.int32Value, 2)
        XCTAssertEqual((json["hash"] as? NSNumber)?.int64Value, 9_007_199_254_740_993)

        struct CollectionCache: Codable {
            let collections: [StarGiftCollection]
        }
        let entry = try XCTUnwrap(CodableEntry(CollectionCache(collections: [current, legacy])))
        let read = try XCTUnwrap(entry.get(CollectionCache.self)).collections
        XCTAssertEqual(read.map(\.id), [8, 7])
        XCTAssertEqual(read.map(\.hash), [9_007_199_254_740_993, Int64.min])
        XCTAssertEqual(read.first?.icon?.fileId.id, 13)
        XCTAssertNil(read.last?.icon)
    }

    func testCollectionEqualityComparesEveryField() {
        let icon = file(1)
        let original = collection(icon: icon)
        XCTAssertEqual(original, collection(icon: file(1)))
        for altered in [
            collection(id: 2, icon: icon), collection(title: "Renamed", icon: icon),
            collection(icon: nil), collection(icon: file(2)),
            collection(icon: icon, count: 4), collection(icon: icon, hash: 5)
        ] {
            XCTAssertNotEqual(original, altered)
        }
    }

    private func assertPlace(_ state: State, proposed: Int64? = nil, proposedDate: Int32? = nil, expected: Int32, approximate: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let place = state.getPlace(myBid: proposed, myBidDate: proposedDate)
        XCTAssertEqual(place?.place, expected, file: file, line: line)
        XCTAssertEqual(place?.isApproximate, approximate, file: file, line: line)
    }

    private func bid(_ position: Int32, _ amount: Int64, _ date: Int32) -> State.BidLevel {
        State.BidLevel(position: position, amount: amount, date: date)
    }

    private func ongoing(_ levels: [State.BidLevel]) -> State.AuctionState {
        .ongoing(version: 1, startDate: 10, endDate: 300, minBidAmount: 1, bidLevels: levels, topBidders: [], nextRoundDate: 100, giftsLeft: 2, currentRound: 1, totalRounds: 3, rounds: [], lastGiftNumber: 0)
    }

    private func makeState(_ auction: State.AuctionState, bid: Int64?, date: Int32?) -> State {
        let gift = StarGift.Gift(id: 12, title: "Fixture", file: file(19), price: 10, convertStars: 9, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil)
        return State(gift: .generic(gift), auctionState: auction, myState: .init(isReturned: false, bidAmount: bid, bidDate: date, minBidAmount: nil, bidPeerId: nil, acquiredCount: 0))
    }

    private func user(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil,
            firstName: "Bidder \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
            flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func collection(id: Int32 = 1, title: String = "Fixture", icon: TelegramMediaFile?, count: Int32 = 3, hash: Int64 = 4) -> StarGiftCollection {
        StarGiftCollection(id: id, title: title, icon: icon, count: count, hash: hash)
    }

    private func file(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "image/png", size: 32, attributes: [], alternativeRepresentations: [])
    }
}
