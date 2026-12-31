import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// A stored story keeps its price, the viewer's own Stars and the top senders, and one stored before they existed reads
/// back as a free story.
final class PaidStoryModelTests: XCTestCase {
    /// The keys a story was stored with before paid stories.
    private struct StoredBefore: Codable {
        struct Views: Codable {
            var seenCount: Int32
            var seenPeerIds: [Int64]
        }

        var id: Int32
        var timestamp: Int32
        var expirationTimestamp: Int32
        var text: String
        var entities: [MessageTextEntity]
        var views: Views?
    }

    /// The same with a price in a state this version does not know.
    private struct StoredByALaterVersion: Codable {
        struct Paid: Codable {
            struct State: Codable {
                var discriminator: Int32
            }

            var amount: Int64
            var state: State
        }

        var id: Int32
        var timestamp: Int32
        var expirationTimestamp: Int32
        var text: String
        var entities: [MessageTextEntity]
        var paid: Paid
    }

    private func roundTrip(_ item: Stories.Item) throws -> Stories.Item {
        return try XCTUnwrap(XCTUnwrap(CodableEntry(item)).get(Stories.Item.self))
    }

    func testAnItemStoredBeforePaidStoriesDecodes() throws {
        let stored = StoredBefore(id: 3, timestamp: 10, expirationTimestamp: 20, text: "hi", entities: [], views: .init(seenCount: 4, seenPeerIds: [5]))
        let item = try XCTUnwrap(XCTUnwrap(CodableEntry(stored)).get(Stories.Item.self))
        XCTAssertEqual(item.id, 3)
        XCTAssertEqual(item.text, "hi")
        XCTAssertNil(item.paid)
        XCTAssertEqual(item.myPaidReactionCount, 0)
        XCTAssertEqual(item.views?.seenCount, 4)
        XCTAssertEqual(item.views?.topReactors, [])
        XCTAssertEqual(item.views?.paidUnlocksCount, 0)
    }

    func testALockedItemRoundTrips() throws {
        let paid = Stories.Item.Paid(amount: 50, state: .locked(dimensions: PixelDimensions(width: 720, height: 1280), videoDuration: 12))
        let item = try self.roundTrip(PaidStoryFixtures.item(paid: paid, myPaidReactionCount: 7))
        XCTAssertEqual(item.paid, paid)
        XCTAssertEqual(item.paid?.isLocked, true)
        XCTAssertEqual(item.myPaidReactionCount, 7)

        let unlocked = Stories.Item.Paid(amount: 50, state: .unlocked)
        XCTAssertEqual(try self.roundTrip(PaidStoryFixtures.item(paid: unlocked)).paid, unlocked)
        XCTAssertFalse(unlocked.isLocked)

        let bare = Stories.Item.Paid(amount: 1, state: .locked(dimensions: nil, videoDuration: nil))
        XCTAssertEqual(try self.roundTrip(PaidStoryFixtures.item(paid: bare)).paid, bare)
    }

    func testTheNameOfMyStarsRoundTrips() throws {
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(30))
        for privacy: TelegramPaidReactionPrivacy? in [.default, .anonymous, .peer(channelId), nil] {
            XCTAssertEqual(try self.roundTrip(PaidStoryFixtures.item(myPaidReactionCount: 7, myPaidReactionPrivacy: privacy)).myPaidReactionPrivacy, privacy)
        }
    }

    func testAnUnknownStateReadsAsAFreeStory() throws {
        let stored = StoredByALaterVersion(id: 3, timestamp: 10, expirationTimestamp: 20, text: "hi", entities: [], paid: .init(amount: 5, state: .init(discriminator: 9)))
        let item = try XCTUnwrap(XCTUnwrap(CodableEntry(stored)).get(Stories.Item.self))
        XCTAssertEqual(item.id, 3)
        XCTAssertNil(item.paid)
    }

    func testTopReactorsRoundTrip() throws {
        let senders = [
            ReactionsMessageAttribute.TopPeer(peerId: nil, count: 90, isTop: true, isMy: false, isAnonymous: true),
            ReactionsMessageAttribute.TopPeer(peerId: PaidStoryFixtures.peer(9), count: 40, isTop: true, isMy: true, isAnonymous: false)
        ]
        let item = try self.roundTrip(PaidStoryFixtures.item(views: PaidStoryFixtures.views(topReactors: senders)))
        XCTAssertEqual(item.views?.topReactors, senders)
    }

    func testViewsWithOnlyTopReactorsAreNotEmpty() {
        XCTAssertTrue(PaidStoryFixtures.views().isEmpty)
        XCTAssertFalse(PaidStoryFixtures.views(topReactors: [.init(peerId: nil, count: 1, isTop: true, isMy: false, isAnonymous: true)]).isEmpty)
    }

    func testTheUnlockCountRoundTrips() throws {
        let views = PaidStoryFixtures.views(paidUnlocksCount: 7)
        XCTAssertEqual(try self.roundTrip(PaidStoryFixtures.item(views: views)).views?.paidUnlocksCount, 7)
        XCTAssertFalse(views.isEmpty)
        XCTAssertNotEqual(views, PaidStoryFixtures.views())
    }

    func testThePaidFieldsTakePartInEquality() {
        let item = PaidStoryFixtures.item()
        XCTAssertNotEqual(item, PaidStoryFixtures.item(paid: .init(amount: 5, state: .unlocked)))
        XCTAssertNotEqual(item, PaidStoryFixtures.item(myPaidReactionCount: 1))
        XCTAssertNotEqual(item, PaidStoryFixtures.item(myPaidReactionPrivacy: .anonymous))
    }
}
