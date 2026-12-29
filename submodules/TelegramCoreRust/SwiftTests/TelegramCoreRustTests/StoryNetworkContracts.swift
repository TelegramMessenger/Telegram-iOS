import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let storyPeer = PeerId(7)
private let storyInput = wireWords(0xdde8a54c) + wireLong(7) + wireLong(1007)
private let storyUser = wireWords(0xf21158c6) + wireLong(7) + wireLong(1007)
private let trueReply = ScriptedEngine.Reply.value(wireWords(0x997275b5))
private let falseReply = ScriptedEngine.Reply.value(wireWords(0xbc799737))
private let failedReply = ScriptedEngine.Reply.error("INVALID")

private func storyString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func storyUpdates(_ records: [Data] = []) -> Data {
    var data = wireWords(0x74ae4240) + wireVector(records)
    data += wireVector([]) + wireVector([])
    return data + wireWords(7200, 0)
}

private func storyPage(_ items: [Data]) -> Data {
    var data = wireWords(0x63c3dd0a, 0, UInt32(items.count)) + wireVector(items)
    data += wireVector([]) + wireVector([])
    return data
}

private var storyViewsWire: Data {
    let heart = wireWords(0x1b2286b8) + storyString("❤")
    let count = wireWords(0xa3d1cb80, 1, 2) + heart + wireWords(5)
    var data = wireWords(0x1f68f201, 31, 23, 6) + wireVector([count])
    data += wireWords(8) + wireVector([wireLong(8), wireLong(9)])
    return data
}

private func storyWire(_ id: UInt32, minimal: Bool = false) -> Data {
    let media = wireWords(0x56e0d474, 0xb2a2f663, 0) + Data(count: 24)
    if minimal {
        return wireWords(0x53a1f8f1, 513, id, 8000, 2100000000) + storyString("new") + media
    }
    var data = wireWords(0x53a1f8f1, 0xf8c0f, id, 7000, 0x59511722) + wireLong(8)
    data += wireWords(0xb826e150, 10) + storyString("Ada")
    data += wireWords(2100000000) + storyString("Hi")
    data += wireVector([wireWords(0xbd610bc9, 0, 2)]) + media
    let except = wireWords(0xe4621141) + wireVector([wireLong(9)])
    data += wireVector([except, wireWords(0xfffe1bac)]) + storyViewsWire
    data += wireWords(0x1b2286b8) + storyString("❤")
    return data + wireVector([wireWords(3), wireWords(6)])
}

private func storyUpdate(_ id: UInt32) -> Data {
    wireWords(0x75b3b798, 0x59511722) + wireLong(7) + storyWire(id)
}

final class StoryNetworkContracts: OfflineAccountCase {
    private func item(_ id: Int32) -> EngineStoryItem {
        EngineStoryItem(id: id, timestamp: 7100, expirationTimestamp: 2100000000, media: .unsupported(TelegramMediaUnsupported()),
            alternativeMediaList: [], mediaAreas: [], text: "saved", entities: [], views: nil, privacy: nil, isPinned: false,
            isExpired: false, isPublic: false, isPending: false, isCloseFriends: true, isContacts: false, isSelectedContacts: false,
            isForwardingDisabled: true, isEdited: false, isMy: true, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [3])
    }

    private func seed(_ account: Account, peer: PeerId = storyPeer, ids: [Int32] = [11]) throws {
        let rows = try ids.map { id -> StoryItemsTableEntry in
            let value = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(item(id).asStoryItem())))
            return StoryItemsTableEntry(value: value, id: id, expirationTimestamp: 2100000000, isCloseFriends: true, isLiveStream: false)
        }
        _ = try first(account.postbox.transaction { transaction in
            transaction.setStoryItems(peerId: peer, items: rows)
            for row in rows {
                transaction.setStory(id: StoryId(peerId: peer, id: row.id), value: row.value)
            }
        })
    }

    private func copies(_ account: Account, peer: PeerId = storyPeer, id: Int32 = 11) throws -> [Stories.Item] {
        let result = try first(account.postbox.transaction { transaction -> [Stories.Item] in
            let cached = transaction.getStory(id: StoryId(peerId: peer, id: id))
            let listed = transaction.getStoryItems(peerId: peer).first { $0.id == id }?.value
            return [cached, listed].compactMap { entry -> Stories.Item? in
                guard case let .item(value) = entry?.get(Stories.StoredItem.self) else { return nil }
                return value
            }
        })
        XCTAssertEqual(result.count, 2)
        return result
    }

    func testUploadAvailabilityMapsLimitPrefixesAndSkipsUnsupportedTargets() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            func check(_ target: Stories.PendingTarget) throws -> StoriesUploadAvailability {
                try first(_internal_checkStoriesUploadAvailability(account: account, target: target))
            }
            guard case .unknownLimit = try check(.botPreview(id: storyPeer, language: nil)) else { return XCTFail() }
            guard case .unknownLimit = try check(.peer(PeerId(9))) else { return XCTFail() }
            engine.enqueue("stories.canSendStory", [.value(wireWords(0xc387c04e, 14)), .error("STORY_SEND_FLOOD_WEEKLY_15"),
                .error("STORY_SEND_FLOOD_MONTHLY_12"), .error("PREMIUM_ACCOUNT_REQUIRED"), .error("STORIES_TOO_MUCH"),
                .error("BOOSTS_REQUIRED_3"), failedReply])
            guard case .available(14) = try check(.peer(storyPeer)) else { return XCTFail() }
            guard case .weeklyLimit = try check(.myStories) else { return XCTFail() }
            guard case .monthlyLimit = try check(.myStories) else { return XCTFail() }
            guard case .premiumRequired = try check(.myStories) else { return XCTFail() }
            guard case .expiringLimit = try check(.myStories) else { return XCTFail() }
            guard case .channelBoostRequired = try check(.myStories) else { return XCTFail() }
            guard case .unknownLimit = try check(.myStories) else { return XCTFail() }
            var expected: [Data] = [wireWords(0x30eb63f0) + storyInput]
            expected += Array(repeating: wireWords(0x30eb63f0, 0x7da07ec9), count: 6)
            XCTAssertEqual(engine.payloads("stories.canSendStory"), expected)
        }
    }

    func testGetStoryMapsMetadataAndCachesOnlyDecodableItems() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            let skipped = wireWords(0xffadc913, 768, 12, 7000, 2100000000)
            engine.enqueue("stories.getStoriesByID", [.value(storyPage([storyWire(11)])), .value(storyPage([skipped])),
                .value(storyPage([wireWords(0x51e6ee4f, 13)])), failedReply])
            func fetch(_ id: Int32, peer: PeerId = storyPeer) throws -> EngineStoryItem? {
                try first(_internal_getStoryById(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peer, id: id))
            }
            XCTAssertNil(try fetch(11, peer: PeerId(99)))
            let story = try XCTUnwrap(fetch(11))
            XCTAssertEqual(story.id, 11)
            XCTAssertEqual(story.timestamp, 7000)
            XCTAssertEqual(story.expirationTimestamp, 2100000000)
            XCTAssertEqual(story.text, "Hi")
            XCTAssertEqual(story.entities, [.init(range: 0..<2, type: .Bold)])
            XCTAssertTrue(story.isEdited && story.isForwardingDisabled && story.isMy)
            XCTAssertFalse(story.isPending || story.isPinned)
            XCTAssertEqual(story.author?.id, PeerId(8))
            XCTAssertEqual(story.folderIds, [3, 6])
            XCTAssertEqual(story.forwardInfo, .unknown(name: "Ada", isModified: true))
            XCTAssertEqual(story.myReaction, .builtin("❤"))
            XCTAssertEqual(story.privacy?.base, .contacts)
            XCTAssertEqual(story.privacy?.additionallyIncludePeers, [PeerId(9)])
            XCTAssertEqual(story.views?.seenPeers.map { $0.id }, [PeerId(8)])
            for id in 12 ... 14 { XCTAssertNil(try fetch(Int32(id))) }
            let entries = try first(account.postbox.transaction { transaction in
                (11 ... 14).map { transaction.getStory(id: StoryId(peerId: storyPeer, id: Int32($0)))?.get(Stories.StoredItem.self) }
            })
            XCTAssertEqual(entries.compactMap { $0?.id }, [11, 12])
            guard case let .placeholder(placeholder) = entries[1] else { return XCTFail() }
            XCTAssertTrue(placeholder.isCloseFriends && placeholder.isLiveItem)
            let expected: [Data] = (11 ... 14).map { wireWords(0x5774ca74) + storyInput + wireVector([wireWords(UInt32($0))]) }
            XCTAssertEqual(engine.payloads("stories.getStoriesByID"), expected)
        }
    }

    func testBatchFetchPreservesRequestOrderAndRejectsAmbiguousRows() throws {
        try withAccount { account, engine in
            let rows: [Data] = [storyWire(5), storyWire(6), storyWire(6), wireWords(0x51e6ee4f, 7),
                wireWords(0xffadc913, 0, 8, 7000, 2100000000), storyWire(9), storyWire(10)]
            engine.enqueue("stories.getStoriesByID", [.value(storyPage(rows)), failedReply])
            func fetch(_ ids: [Int32]) throws -> [Int32] {
                let signal = _internal_getStoriesById(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
                    peer: .user(id: 7, accessHash: 1007), ids: ids)
                return try first(signal).map { $0.id }
            }
            XCTAssertEqual(try fetch([-1, 0]), [])
            XCTAssertEqual(try fetch([9, 0, 9, 5, -1, 6, 7, 8, 11]), [9, 5])
            XCTAssertEqual(try fetch([9]), [])
            let ids: [UInt32] = [9, 5, 6, 7, 8, 11]
            let prefix = wireWords(0x5774ca74) + storyInput
            let expected: [Data] = [prefix + wireVector(ids.map { wireWords($0) }), prefix + wireVector([wireWords(9)])]
            XCTAssertEqual(engine.payloads("stories.getStoriesByID"), expected)
        }
    }

    func testRefreshMergesMinimalItemsPreservesDuplicatesAndTombstonesMissingRows() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            try seed(account, ids: [11, 12, 13, 14, 15])
            let rows = [storyWire(11, minimal: true), storyWire(12), storyWire(12), wireWords(0x51e6ee4f, 13), wireWords(0xffadc913, 0, 15, 7000, 2100000000)]
            engine.enqueue("stories.getStoriesByID", [.value(storyPage(rows)), failedReply])
            func refresh(_ ids: [Int32], skip: Bool = false) throws {
                XCTAssertTrue(try terminal(_internal_refreshStories(account: account, peerId: storyPeer, ids: ids, skipDeleted: skip)))
            }
            try refresh([0, -1])
            try refresh([11, 12, 13, 14, 15, 11, 0])
            try refresh([13, 14], skip: true)
            try refresh([11])
            for copy in try copies(account) {
                XCTAssertEqual(copy.text, "new")
                XCTAssertTrue(copy.isMy)
                XCTAssertEqual(copy.timestamp, 8000)
            }
            XCTAssertEqual(try copies(account, id: 12).map { $0.text }, ["saved", "saved"])
            XCTAssertEqual(try copies(account, id: 15).map { $0.text }, ["saved", "saved"])
            let active = try first(account.postbox.transaction { $0.getStoryItems(peerId: storyPeer).map { $0.id } })
            XCTAssertEqual(active, [11, 12, 15])
            for id: Int32 in [13, 14] {
                let tombstone = try first(account.postbox.transaction { $0.getStory(id: StoryId(peerId: storyPeer, id: id)) })
                XCTAssertEqual(tombstone, CodableEntry(data: Data()))
            }
            let prefix = wireWords(0x5774ca74) + storyInput
            let expected: [Data] = [prefix + wireVector((11 ... 15).map { wireWords(UInt32($0)) }), prefix + wireVector([wireWords(11)])]
            XCTAssertEqual(engine.payloads("stories.getStoriesByID"), expected)
        }
    }

    func testPrivacyUsesSelfFallbackDeduplicatesUsersAndCommitsBothCaches() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            try seed(account, peer: account.peerId)
            let success = ScriptedEngine.Reply.value(storyUpdates())
            engine.enqueue("stories.editStory", [failedReply, .error("STORY_NOT_MODIFIED"), success, success, success])
            func edit(_ base: EngineStoryPrivacy.Base, _ peers: [PeerId]) throws -> Bool {
                let privacy = EngineStoryPrivacy(base: base, additionallyIncludePeers: peers)
                return try terminal(_internal_editStoryPrivacy(account: account, id: 11, privacy: privacy))
            }
            XCTAssertFalse(try edit(.everyone, [PeerId(99)]))
            XCTAssertFalse(try edit(.everyone, [storyPeer]))
            for copy in try copies(account, peer: account.peerId) { XCTAssertNil(copy.privacy) }
            XCTAssertTrue(try edit(.contacts, [storyPeer, storyPeer]))
            for copy in try copies(account, peer: account.peerId) {
                XCTAssertEqual(copy.privacy?.base, .contacts)
                XCTAssertEqual(copy.privacy?.additionallyIncludePeers, [storyPeer, storyPeer])
                XCTAssertEqual(copy.text, "saved")
                XCTAssertTrue(copy.isCloseFriends && copy.isForwardingDisabled)
            }
            XCTAssertTrue(try edit(.closeFriends, [storyPeer]))
            XCTAssertTrue(try edit(.nobody, [storyPeer]))
            XCTAssertTrue(try edit(.nobody, []))
            for copy in try copies(account, peer: account.peerId) {
                XCTAssertEqual(copy.privacy?.base, .nobody)
                XCTAssertEqual(copy.privacy?.additionallyIncludePeers, [])
                XCTAssertEqual(copy.folderIds, [3])
            }
            let prefix = wireWords(0x2c63a72b, 4, 0x7da07ec9, 11)
            let allow = wireWords(0x131cc67f) + wireVector([storyUser])
            let deny = wireWords(0x90110467) + wireVector([storyUser])
            let onlySelf = wireWords(0x131cc67f) + wireVector([wireWords(0xf7c1b13f)])
            let expected: [Data] = [
                prefix + wireVector([deny, wireWords(0x184b35ce)]),
                prefix + wireVector([deny, wireWords(0x0d09e07b)]),
                prefix + wireVector([allow, wireWords(0x2f453e49)]),
                prefix + wireVector([allow]), prefix + wireVector([onlySelf])
            ]
            XCTAssertEqual(engine.payloads("stories.editStory"), expected)
        }
    }

    func testCaptionEditingDistinguishesUnchangedInvalidAndMissingPeers() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let entity = MessageTextEntity(range: 0..<2, type: .Bold)
            engine.enqueue("stories.editStory", [.value(storyUpdates([storyUpdate(11)])), .error("STORY_NOT_MODIFIED"), failedReply])
            func edit(peer: PeerId = storyPeer, exceptions: [PeerId] = []) throws -> Int32? {
                let privacy = EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: exceptions)
                let signal = _internal_editStory(account: account, peerId: peer, id: 11, media: nil, mediaAreas: [],
                    text: "Hi", entities: [entity], privacy: privacy)
                guard case let .completed(id) = try first(signal) else { XCTFail(); return nil }
                return id
            }
            XCTAssertNil(try edit(peer: PeerId(99)))
            XCTAssertNil(try edit(exceptions: [PeerId(99)]))
            XCTAssertEqual(try edit(), 11)
            XCTAssertEqual(try edit(), 11)
            XCTAssertNil(try edit())
            var request = wireWords(0x2c63a72b, 14) + storyInput + wireWords(11)
            request += wireVector([]) + storyString("Hi")
            request += wireVector([wireWords(0xbd610bc9, 0, 2)])
            request += wireVector([wireWords(0x184b35ce)])
            let expected: [Data] = Array(repeating: request, count: 3)
            XCTAssertEqual(engine.payloads("stories.editStory"), expected)
        }
    }

    func testLiveStartEncodesPaidAndFreeStreamsAndMapsStoryUpdate() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            engine.enqueue("stories.startLive", [failedReply, .value(storyUpdates()), .value(storyUpdates([storyUpdate(42)]))])
            func start(_ stars: Int64?, exceptions: [PeerId] = []) throws -> EngineStoryItem? {
                let privacy = EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: exceptions)
                return try first(_internal_beginStoryLivestream(account: account, peerId: storyPeer, rtmp: stars != nil,
                    privacy: privacy, isForwardingDisabled: stars != nil, messagesEnabled: stars != nil, sendPaidMessageStars: stars))
            }
            XCTAssertNil(try start(nil, exceptions: [PeerId(99)]))
            XCTAssertNil(try start(nil))
            XCTAssertNil(try start(0))
            let live = try XCTUnwrap(start(5))
            XCTAssertEqual(live.id, 42)
            XCTAssertEqual(live.text, "Hi")
            XCTAssertEqual(live.author?.id, PeerId(8))
            XCTAssertEqual(live.views?.seenPeers.map { $0.id }, [PeerId(8)])
            XCTAssertEqual(live.views?.reactedCount, 8)
            XCTAssertEqual(live.forwardInfo, .unknown(name: "Ada", isModified: true))
            XCTAssertEqual(live.privacy?.base, .contacts)
            let requests = engine.payloads("stories.startLive")
            XCTAssertEqual(requests.count, 3)
            let flags: [UInt32] = [64, 112, 240]
            let tails: [Data] = [wireWords(0xbc799737), wireWords(0x997275b5), wireWords(0x997275b5) + wireLong(5)]
            for (index, request) in requests.prefix(3).enumerated() {
                let prefix = wireWords(0xd069ccde, flags[index], 0x7da07ec9) + wireVector([wireWords(0x184b35ce)])
                XCTAssertEqual(request.prefix(prefix.count), prefix)
                XCTAssertEqual(request.dropFirst(prefix.count + 8), tails[index])
            }
        }
    }

    func testPinningSortsKeysAndTopOrderRetainsFirstOccurrence() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            try seed(account, ids: [11, 12])
            let vector = wireVector([wireWords(11), wireWords(12)])
            engine.enqueue("stories.togglePinned", [failedReply, .value(vector), .value(vector)])
            func pin(_ ids: [Int32: EngineStoryItem], _ enabled: Bool, peer: PeerId = storyPeer) throws -> Bool {
                try terminal(_internal_updateStoriesArePinned(account: account, peerId: peer, ids: ids, isPinned: enabled))
            }
            let items: [Int32: EngineStoryItem] = [12: item(12), 11: item(11)]
            XCTAssertTrue(try pin([:], true))
            XCTAssertFalse(try pin([11: item(12)], true))
            XCTAssertFalse(try pin(items, true, peer: PeerId(99)))
            XCTAssertFalse(try pin(items, true))
            XCTAssertEqual(try copies(account).map { $0.isPinned }, [false, false])
            for flag in [true, false] {
                XCTAssertTrue(try pin(items, flag))
                for id: Int32 in [11, 12] {
                    for copy in try copies(account, id: id) {
                        XCTAssertEqual(copy.isPinned, flag)
                        XCTAssertTrue(copy.isCloseFriends && copy.isForwardingDisabled)
                        XCTAssertEqual(copy.text, "saved")
                    }
                }
            }
            let prefix = wireWords(0x9a75a1ef) + storyInput + vector
            let expected: [Data] = [prefix + wireWords(0x997275b5), prefix + wireWords(0x997275b5), prefix + wireWords(0xbc799737)]
            XCTAssertEqual(engine.payloads("stories.togglePinned"), expected)
            engine.enqueue("stories.togglePinnedToTop", [failedReply, falseReply, trueReply])
            for result in [false, false, true] {
                let signal = _internal_updatePinnedToTopStories(account: account, peerId: storyPeer, ids: [12, 11, 12])
                XCTAssertEqual(try terminal(signal), result)
            }
            let topRequest = wireWords(0x0b297e9b) + storyInput + wireVector([wireWords(12), wireWords(11)])
            XCTAssertEqual(engine.payloads("stories.togglePinnedToTop"), Array(repeating: topRequest, count: 3))
        }
    }

    func testDeleteCommitsOnlyAfterSuccessAndLeavesUnrelatedRows() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            try seed(account, ids: [11, 12, 13])
            engine.enqueue("stories.deleteStories", [failedReply, .value(wireVector([wireWords(13), wireWords(11)]))])
            func remove(_ ids: [Int32], peer: PeerId = storyPeer) throws -> Bool {
                try terminal(_internal_deleteStories(account: account, peerId: peer, ids: ids))
            }
            XCTAssertTrue(try remove([]))
            XCTAssertFalse(try remove([11], peer: PeerId(99)))
            XCTAssertFalse(try remove([13, 11, 13]))
            XCTAssertEqual(try copies(account).map { $0.id }, [11, 11])
            XCTAssertTrue(try remove([13, 11, 13]))
            XCTAssertEqual(try copies(account, id: 12).map { $0.id }, [12, 12])
            let rows = try first(account.postbox.transaction { $0.getStoryItems(peerId: storyPeer).map { $0.id } })
            XCTAssertEqual(rows, [12])
            for id: Int32 in [11, 13] {
                let entry = try first(account.postbox.transaction { $0.getStory(id: StoryId(peerId: storyPeer, id: id)) })
                XCTAssertEqual(entry, CodableEntry(data: Data()))
            }
            let request = wireWords(0xae59db5f) + storyInput + wireVector([wireWords(13), wireWords(11)])
            XCTAssertEqual(engine.payloads("stories.deleteStories"), [request, request])
        }
    }

    func testViewCountsRequireMatchingCardinalityAndPreserveIdOrder() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            func response(_ records: [Data]) -> ScriptedEngine.Reply {
                .value(wireWords(0xde9eed1d) + wireVector(records) + wireVector([]))
            }
            engine.enqueue("stories.getStoriesViews", [failedReply, response([storyViewsWire]),
                response([storyViewsWire, wireWords(0x1f68f201, 0, 4)])])
            func views(_ peer: PeerId) throws -> [Int32: Stories.Item.Views] {
                try first(_internal_getStoryViews(account: account, peerId: peer, ids: [12, 11]))
            }
            XCTAssertTrue(try views(PeerId(99)).isEmpty)
            XCTAssertTrue(try views(storyPeer).isEmpty)
            XCTAssertTrue(try views(storyPeer).isEmpty)
            let result = try views(storyPeer)
            let rich = try XCTUnwrap(result[12])
            XCTAssertEqual(rich.seenCount, 23)
            XCTAssertEqual(rich.forwardCount, 6)
            XCTAssertEqual(rich.reactedCount, 8)
            XCTAssertEqual(rich.seenPeerIds, [PeerId(8), PeerId(9)])
            XCTAssertEqual(rich.reactions, [MessageReaction(value: .builtin("❤"), count: 5, chosenOrder: 2)])
            XCTAssertTrue(rich.hasList)
            let sparse = Stories.Item.Views(seenCount: 4, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], hasList: false)
            XCTAssertEqual(result[11], sparse)
            let request = wireWords(0x28e16cc8) + storyInput + wireVector([wireWords(12), wireWords(11)])
            XCTAssertEqual(engine.payloads("stories.getStoriesViews"), Array(repeating: request, count: 3))
        }
    }

    func testReadBoundaryNeverRegressesAndPinnedViewsAreIndependent() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            func read(_ id: UInt32) -> Data {
                wireWords(0xf74e932b, 0x59511722) + wireLong(7) + wireWords(id)
            }
            func boundary() throws -> Int32? {
                try first(account.postbox.transaction { $0.getPeerStoryState(peerId: storyPeer)?.maxSeenId })
            }
            engine.enqueue("stories.getAllReadPeerStories", [.value(storyUpdates([read(20)])), .value(storyUpdates([read(17)])),
                .value(storyUpdates([read(23)])), failedReply])
            for expected: Int32 in [20, 20, 23, 23] {
                XCTAssertTrue(try terminal(_internal_refreshSeenStories(postbox: account.postbox, network: account.network)))
                XCTAssertEqual(try boundary(), expected)
            }
            engine.enqueue("stories.incrementStoryViews", [failedReply, trueReply])
            for _ in 0 ..< 2 {
                XCTAssertTrue(try terminal(_internal_markStoryAsSeen(account: account, peerId: storyPeer, id: 30, asPinned: true)))
                XCTAssertEqual(try boundary(), 23)
            }
            for id: Int32 in [28, 22] {
                XCTAssertTrue(try terminal(_internal_markStoryAsSeen(account: account, peerId: storyPeer, id: id, asPinned: false)))
                XCTAssertEqual(try boundary(), 28)
            }
            let request = wireWords(0xb2028afb) + storyInput + wireVector([wireWords(30)])
            XCTAssertEqual(engine.payloads("stories.incrementStoryViews"), [request, request])
        }
    }

    func testHiddenStatePersistsOnFailureAndLinkExportFallsBackToNil() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            engine.enqueue("stories.togglePeerStoriesHidden", [failedReply, trueReply])
            XCTAssertTrue(try terminal(_internal_updatePeerStoriesHidden(account: account, id: PeerId(99), isHidden: true)))
            for hidden in [true, false] {
                XCTAssertTrue(try terminal(_internal_updatePeerStoriesHidden(account: account, id: storyPeer, isHidden: hidden)))
                let value = try first(account.postbox.transaction { ($0.getPeer(storyPeer) as? TelegramUser)?.storiesHidden })
                XCTAssertEqual(value, hidden)
            }
            let prefix = wireWords(0xbd0415c4) + storyInput
            let expected: [Data] = [prefix + wireWords(0x997275b5), prefix + wireWords(0xbc799737)]
            XCTAssertEqual(engine.payloads("stories.togglePeerStoriesHidden"), expected)
            let link = "https://t.me/fixture/s/11"
            engine.enqueue("stories.exportStoryLink", [failedReply, .value(wireWords(0x3fc9053b) + storyString(link))])
            XCTAssertNil(try first(_internal_exportStoryLink(account: account, peerId: PeerId(99), id: 11)))
            XCTAssertNil(try first(_internal_exportStoryLink(account: account, peerId: storyPeer, id: 11)))
            XCTAssertEqual(try first(_internal_exportStoryLink(account: account, peerId: storyPeer, id: 11)), link)
            let request = wireWords(0x7b8def20) + storyInput + wireWords(11)
            XCTAssertEqual(engine.payloads("stories.exportStoryLink"), [request, request])
        }
    }

    func testUnchangedReactionsAndStarsApplyToBothStoryCopies() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            try seed(account)
            engine.enqueue("stories.sendReaction", [.error("STORY_NOT_MODIFIED"), .error("STORY_NOT_MODIFIED")])
            for reaction: MessageReaction.Reaction? in [.stars, .builtin("❤"), nil] {
                XCTAssertTrue(try terminal(_internal_setStoryReaction(account: account, peerId: storyPeer, id: 11, reaction: reaction)))
                let expected: MessageReaction.Reaction? = reaction == .stars ? nil : reaction
                for copy in try copies(account) { XCTAssertEqual(copy.myReaction, expected) }
            }
            for count in [0, -1, Int.max] {
                XCTAssertTrue(try terminal(_internal_sendStoryStars(account: account, peerId: storyPeer, id: 11, count: count)))
            }
            for copy in try copies(account) {
                XCTAssertNil(copy.myReaction)
                XCTAssertNil(copy.views)
            }
            let steps: [(sent: Int, cached: Int32, listed: Int32)] = [(3, 6, 3), (4, 11, 7)]
            for step in steps {
                XCTAssertTrue(try terminal(_internal_sendStoryStars(account: account, peerId: storyPeer, id: 11, count: step.sent)))
                let stored = try copies(account)
                for (copy, count) in zip(stored, [step.cached, step.listed]) {
                    XCTAssertEqual(copy.myReaction, .stars)
                    XCTAssertEqual(copy.views?.reactedCount, 1)
                    XCTAssertEqual(copy.views?.reactions, [MessageReaction(value: .stars, count: count, chosenOrder: 0)])
                    XCTAssertEqual(copy.text, "saved")
                }
            }
            let prefix = wireWords(0x7fd736b2, 0) + storyInput + wireWords(11)
            let expected: [Data] = [prefix + wireWords(0x1b2286b8) + storyString("❤"), prefix + wireWords(0x79f5d419)]
            XCTAssertEqual(engine.payloads("stories.sendReaction"), expected)
        }
    }

    func testStealthModeUsesConfiguredPeriodsEvenWhenRequestFails() throws {
        try withAccount { account, engine in
            _ = try first(account.postbox.transaction { transaction in
                let config = AppConfiguration(data: .dictionary([
                    "stories_stealth_future_period": .number(120), "stories_stealth_cooldown_period": .number(600)
                ]), hash: 1)
                transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(config))
            })
            engine.enqueue("stories.activateStealthMode", [failedReply, .value(storyUpdates())])
            for _ in 0 ..< 2 {
                let start = Int32(Date().timeIntervalSince1970)
                XCTAssertTrue(try terminal(_internal_enableStoryStealthMode(account: account)))
                let end = Int32(Date().timeIntervalSince1970)
                let mode = try first(account.postbox.transaction { _internal_getStoryConfigurationState(transaction: $0).stealthModeState })
                let active = try XCTUnwrap(mode.activeUntilTimestamp)
                let cooldown = try XCTUnwrap(mode.cooldownUntilTimestamp)
                XCTAssertTrue((start ... end).contains(active - 120))
                XCTAssertTrue((start ... end).contains(cooldown - 600))
            }
            let expected: [Data] = [wireWords(0x57bbd166, 3), wireWords(0x57bbd166, 3)]
            XCTAssertEqual(engine.payloads("stories.activateStealthMode"), expected)
        }
    }
}
