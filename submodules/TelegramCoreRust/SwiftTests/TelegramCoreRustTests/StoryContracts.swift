import XCTest
import Postbox
@testable import TelegramCore

final class StoryContracts: XCTestCase {
    private typealias Views = Stories.Item.Views

    private func decode<T: Decodable>(_ type: T.Type, _ object: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    private func fields<T: Encodable>(_ object: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(object)) as? [String: Any])
    }

    private func views(_ count: Int, _ reactions: [MessageReaction]) -> Views {
        Views(seenCount: 0, reactedCount: count, forwardCount: 0, seenPeerIds: [], reactions: reactions, hasList: false)
    }

    func testPrivacyRejectsUnknownAudienceButPreservesExplicitExceptions() throws {
        let privacy = try decode(Stories.Item.Privacy.self, ["base": 99, "addPeers": [12, 9, 12]])
        let engine = EngineStoryPrivacy(privacy)
        XCTAssertEqual(engine.base, .nobody)
        XCTAssertEqual(engine.additionallyIncludePeers, [PeerId(12), PeerId(9), PeerId(12)])
        let stored = try fields(privacy)
        XCTAssertEqual(stored["base"] as? Int, 3)
        XCTAssertEqual(stored["addPeers"] as? [Int], [12, 9, 12])
        let bases: [Stories.Item.Privacy.Base] = [.everyone, .contacts, .closeFriends, .nobody]
        for (index, base) in bases.enumerated() {
            XCTAssertEqual(try fields(base)["value"] as? Int, index)
            XCTAssertEqual(try decode(Stories.Item.Privacy.Base.self, ["value": index]), base)
        }
    }

    func testForwardAttributionRequiresKnownPeerButAllowsAnonymousName() throws {
        let known = try decode(Stories.Item.ForwardInfo.self, ["discriminator": 0, "authorPeerId": 11, "storyId": 7])
        XCTAssertEqual(known, .known(peerId: PeerId(11), storyId: 7, isModified: false))
        XCTAssertNil(EngineStoryItem.ForwardInfo(known, peers: [:]))
        let unknown = Stories.Item.ForwardInfo.unknown(name: "Ada", isModified: true)
        let wire = try fields(unknown)
        XCTAssertEqual(wire["discriminator"] as? Int, 1)
        XCTAssertEqual(wire["authorName"] as? String, "Ada")
        XCTAssertNil(wire["authorPeerId"])
        XCTAssertEqual(EngineStoryItem.ForwardInfo(unknown, peers: [:]), .unknown(name: "Ada", isModified: true))
        XCTAssertThrowsError(try decode(Stories.Item.ForwardInfo.self, ["discriminator": -1]))
    }

    func testViewCountersClampAndLegacyViewListsRemainAvailable() throws {
        let legacy = try decode(Views.self, ["seenCount": 0, "seenPeerIds": []])
        XCTAssertEqual(legacy, Views(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], hasList: true))
        XCTAssertFalse(legacy.isEmpty)
        XCTAssertTrue(views(0, []).isEmpty)
        let large = Views(seenCount: Int.max, reactedCount: Int.min, forwardCount: Int.max, seenPeerIds: [PeerId(9), PeerId(4)], reactions: [], hasList: false)
        let wire = try fields(large)
        XCTAssertEqual(wire["seenCount"] as? Int, 2_147_483_647)
        XCTAssertEqual(wire["reactedCount"] as? Int, -2_147_483_648)
        XCTAssertEqual(wire["forwardCount"] as? Int, 2_147_483_647)
        XCTAssertEqual(wire["seenPeerIds"] as? [Int], [9, 4])
    }

    func testChannelSwitchRemovesOldReactionAndPreservesPaidSelection() throws {
        let initial = views(7, [
            .init(value: .builtin("🔥"), count: 1, chosenOrder: 1),
            .init(value: .stars, count: 20, chosenOrder: 2),
            .init(value: .custom(99), count: 2, chosenOrder: 3),
            .init(value: .custom(55), count: 4, chosenOrder: 4)
        ])
        let result = try XCTUnwrap(_internal_updateStoryViewsForMyReaction(isChannel: true, views: initial, previousReaction: .builtin("🔥"), reaction: .custom(99)))
        XCTAssertEqual(result.reactedCount, 7)
        XCTAssertEqual(result.reactions, [
            .init(value: .stars, count: 20, chosenOrder: 2),
            .init(value: .custom(99), count: 3, chosenOrder: 0),
            .init(value: .custom(55), count: 4, chosenOrder: nil)
        ])
        XCTAssertEqual(initial.reactions.count, 4)
    }

    func testStarReactionsSaturateWithoutDoubleCountingTheViewer() throws {
        let first = try XCTUnwrap(_internal_updateStoryViewsForMyReaction(isChannel: false, views: nil, previousReaction: nil, reaction: .stars, addedCount: 6))
        XCTAssertEqual(first, views(1, [.init(value: .stars, count: 6, chosenOrder: 0)]))
        let second = _internal_updateStoryViewsForMyReaction(isChannel: false, views: first, previousReaction: .stars, reaction: .stars, addedCount: Int(Int32.max))
        XCTAssertEqual(second, views(1, [.init(value: .stars, count: .max, chosenOrder: 0)]))
        for invalid in [-1, 0, Int(Int32.max) + 1] {
            XCTAssertNil(_internal_updateStoryViewsForMyReaction(isChannel: true, views: nil, previousReaction: nil, reaction: .stars, addedCount: invalid))
        }
    }

    func testRemovingTheLastReactionClearsEmptyViewsAndOrdinaryPrivateReadsStayUnchanged() {
        let initial = views(1, [.init(value: .custom(7), count: 1, chosenOrder: 0)])
        XCTAssertNil(_internal_updateStoryViewsForMyReaction(isChannel: true, views: initial, previousReaction: .custom(7), reaction: nil))
        XCTAssertEqual(_internal_updateStoryViewsForMyReaction(isChannel: false, views: initial, previousReaction: .custom(7), reaction: nil), initial)
        XCTAssertEqual(_internal_updateStoryViewsForMyReaction(isChannel: true, views: initial, previousReaction: .custom(7), reaction: .custom(7)), initial)
    }

    func testPlaceholderTagsAndMissingLegacyFlags() throws {
        let old = try decode(Stories.StoredItem.self, ["d": 1, "p": ["id": 17, "timestamp": 20, "expirationTimestamp": 60]])
        XCTAssertEqual([old.id, old.timestamp, old.expirationTimestamp], [17, 20, 60])
        XCTAssertFalse(old.isCloseFriends)
        XCTAssertFalse(old.isLiveStream)
        let live = Stories.StoredItem.placeholder(.init(id: 17, timestamp: 20, expirationTimestamp: 60, isCloseFriends: true, isLiveItem: true))
        let wire = try fields(live)
        XCTAssertEqual(wire["d"] as? Int, 1)
        XCTAssertNil(wire["i"])
        let payload = try XCTUnwrap(wire["p"] as? [String: Any])
        XCTAssertEqual(payload["clf"] as? Bool, true)
        XCTAssertEqual(payload["liv"] as? Bool, true)
        XCTAssertEqual(try decode(Stories.StoredItem.self, wire), live)
        XCTAssertThrowsError(try decode(Stories.StoredItem.self, ["d": 2]))
    }

    func testLegacySingleMediaMigratesUnlessCurrentArrayIsPresent() throws {
        initializeAccountManagement()
        let preview = TelegramMediaImage(imageId: .init(namespace: Namespaces.Media.CloudImage, id: 72), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let encoded = PostboxEncoder()
        encoded.encodeRootObject(preview)
        var row: [String: Any] = [
            "id": 11, "timestamp": 100, "expirationTimestamp": 200, "text": "old", "entities": [],
            "alternativeMedia": encoded.makeData().base64EncodedString()
        ]
        let item = try decode(Stories.Item.self, row)
        XCTAssertNil(item.media)
        XCTAssertEqual(item.alternativeMediaList.compactMap { $0.id?.id }, [72])
        XCTAssertFalse(item.isEdited)
        XCTAssertFalse(item.isMy)
        XCTAssertFalse(item.isForwardingDisabled)
        XCTAssertTrue(item.mediaAreas.isEmpty)
        let current = try fields(item)
        XCTAssertNil(current["alternativeMedia"])
        XCTAssertEqual((current["alternativeMediaList"] as? [String])?.count, 1)
        row["alternativeMediaList"] = []
        XCTAssertTrue(try decode(Stories.Item.self, row).alternativeMediaList.isEmpty)
    }

    func testLiveItemPreservesAttributionAndSupportsExplicitViewRemoval() throws {
        initializeAccountManagement()
        let stream = TelegramMediaLiveStream(call: .init(id: 77, accessHash: -65), kind: .rtc)
        let original = Stories.Item(
            id: 9, timestamp: 300, expirationTimestamp: 360, media: stream, alternativeMediaList: [],
            mediaAreas: [], text: "Live", entities: [], views: nil,
            privacy: .init(base: .closeFriends, additionallyIncludePeers: [PeerId(4)]),
            isPinned: true, isExpired: false, isPublic: false, isCloseFriends: true, isContacts: false,
            isSelectedContacts: false, isForwardingDisabled: true, isEdited: true, isMy: true, myReaction: nil,
            forwardInfo: .unknown(name: "Ada", isModified: true), music: nil, authorId: PeerId(8), folderIds: [7, 5]
        )
        let reacted = _internal_storyWithReaction(original, isChannel: true, reaction: .builtin("🔥"))
        XCTAssertNil(original.views)
        XCTAssertEqual(reacted.views, views(1, [.init(value: .builtin("🔥"), count: 1, chosenOrder: 0)]))
        let stored = Stories.StoredItem.item(reacted)
        XCTAssertTrue(stored.isLiveStream)
        XCTAssertTrue(stored.isCloseFriends)
        XCTAssertEqual([stored.id, stored.timestamp, stored.expirationTimestamp], [9, 300, 360])
        let wire = try fields(stored)
        XCTAssertEqual(wire["d"] as? Int, 0)
        XCTAssertNil(wire["p"])
        let payload = try XCTUnwrap(wire["i"] as? [String: Any])
        XCTAssertEqual(payload["authorId"] as? Int, 8)
        XCTAssertEqual(payload["folderIds"] as? [Int], [7, 5])
        XCTAssertEqual(payload["isMy"] as? Bool, true)
        XCTAssertEqual(payload["isForwardingDisabled"] as? Bool, true)
        let restored = try decode(Stories.StoredItem.self, wire)
        XCTAssertEqual(restored, stored)
        guard case let .item(decoded) = restored else { return XCTFail() }
        XCTAssertTrue(decoded.isLiveStream)
        XCTAssertEqual((decoded.media as? TelegramMediaLiveStream)?.call.id, 77)
        let cleared = _internal_storyWithReaction(decoded, isChannel: true, reaction: .custom(13), views: .some(nil))
        XCTAssertNil(cleared.views)
        XCTAssertEqual(cleared.myReaction, .custom(13))
        XCTAssertEqual(cleared.forwardInfo, .unknown(name: "Ada", isModified: true))
        XCTAssertEqual(cleared.privacy?.base, .closeFriends)
        let replaced = _internal_storyWithReaction(cleared, isChannel: true, reaction: nil, views: .some(views(14, [])))
        XCTAssertEqual(replaced.views?.reactedCount, 14)
    }

    func testSubscriptionRefreshBitsAndPeerReadProjection() throws {
        let legacy = try decode(Stories.SubscriptionsState.self, ["opaqueState": "old", "hasMore": false])
        XCTAssertEqual(legacy.refreshId, 0)
        let state = Stories.SubscriptionsState(opaqueState: "page", refreshId: UInt64.max, hasMore: true)
        let wire = try fields(state)
        XCTAssertEqual(wire["refreshId"] as? Int, -1)
        XCTAssertEqual(wire["opaqueState"] as? String, "page")
        XCTAssertEqual(wire["hasMore"] as? Bool, true)
        XCTAssertEqual(try decode(Stories.SubscriptionsState.self, wire), state)
        let read = try decode(Stories.PeerState.self, ["rid": 91])
        let projected = read.postboxRepresentation
        XCTAssertEqual(projected.maxSeenId, 91)
        XCTAssertEqual(projected.entry.get(Stories.PeerState.self), Stories.PeerState(maxReadId: 91))
        XCTAssertEqual(try fields(read)["rid"] as? Int, 91)
    }

    func testStealthExpiryClearsEachDeadlineIndependently() {
        let expired = Stories.StealthModeState(activeUntilTimestamp: 0, cooldownUntilTimestamp: .max)
        let cooling = expired.actualizedNow()
        XCTAssertNil(cooling.activeUntilTimestamp)
        XCTAssertEqual(cooling.cooldownUntilTimestamp, Int32.max)
        let active = Stories.StealthModeState(activeUntilTimestamp: .max, cooldownUntilTimestamp: 0).actualizedNow()
        XCTAssertEqual(active.activeUntilTimestamp, Int32.max)
        XCTAssertNil(active.cooldownUntilTimestamp)
    }
}
