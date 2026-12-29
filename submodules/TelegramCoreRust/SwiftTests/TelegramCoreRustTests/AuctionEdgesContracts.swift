import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func auctionEdgeBytes(_ bytes: Data) -> Data {
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func auctionEdgeText(_ text: String) -> Data {
    auctionEdgeBytes(Data(text.utf8))
}

private func auctionEdgePeer(_ id: Int64, group: Bool = false) -> Data {
    wireWords(group ? 0x36c6019a : 0x59511722) + wireLong(id)
}

private func auctionEdgeInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func auctionEdgeSavedReference(_ id: Int64, owner: Int64 = 41) -> Data {
    wireWords(0xf101aa7f) + auctionEdgeInputPeer(owner) + wireLong(id)
}

private func auctionEdgeSlug(_ slug: String) -> Data {
    wireWords(0x2085c238) + auctionEdgeText(slug)
}

private func auctionEdgeUser(_ id: Int64, name: String) -> Data {
    wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + auctionEdgeText(name)
}

private func auctionEdgeGroup(_ id: Int64, title: String) -> Data {
    wireWords(0x41cbf256, 0) + wireLong(id) + auctionEdgeText(title) + wireWords(0x37c1011c, 4, 7200, 1)
}

private func auctionEdgeDocument(_ id: Int64) -> Data {
    var data = wireWords(0x8fd4c4d8, 0) + wireLong(id) + wireLong(194)
    data += auctionEdgeBytes(Data([8, 19])) + wireWords(7200) + auctionEdgeText("image/png")
    return data + wireLong(174) + wireWords(4) + wireVector([])
}

private func auctionEdgeCollection(_ id: UInt32, title: String, count: UInt32, hash: Int64, icon: Int64? = nil) -> Data {
    var data = wireWords(0x9d6b13b0, icon == nil ? 0 : 1, id) + auctionEdgeText(title)
    if let icon { data += auctionEdgeDocument(icon) }
    return data + wireWords(count) + wireLong(hash)
}

private func auctionEdgeCollections(_ collections: [Data]) -> Data {
    wireWords(0x8a2932f3) + wireVector(collections)
}

private func auctionEdgeCollectionsRequest(hash: Int64) -> Data {
    wireWords(0x981b91dd) + auctionEdgeInputPeer(41) + wireLong(hash)
}

private func auctionEdgeAuctionGift(_ id: Int64, valid: Bool = true) -> Data {
    let file = valid ? auctionEdgeDocument(id + 100) : wireWords(0x36f8c871) + wireLong(id + 100)
    var data = wireWords(0x313a9547, 1 << 11) + wireLong(id) + file + wireLong(125) + wireLong(25)
    data += auctionEdgeText("gift-\(id)") + wireWords(7, 2_000_000_000)
    return data
}

private func auctionEdgeUniqueGift(_ id: Int64, slug: String) -> Data {
    var data = wireWords(0xc6f3afb3, 0) + wireLong(id) + wireLong(21)
    data += auctionEdgeText("Fixture") + auctionEdgeText(slug) + wireWords(12)
    return data + wireVector([]) + wireWords(7, 70)
}

private func auctionEdgeSavedGift(_ id: Int64, gift: Int64, slug: String, pinned: Bool = false) -> Data {
    wireWords(0x41df43fc, pinned ? 0x1800 : 0x800, 7200) + auctionEdgeUniqueGift(gift, slug: slug) + wireLong(id)
}

private func auctionEdgeSavedPage(_ gifts: [Data]) -> Data {
    wireWords(0x95f389b1, 0, UInt32(gifts.count)) + wireVector(gifts) + wireVector([]) + wireVector([])
}

private func auctionEdgeOngoing(version: UInt32, bidders: [Int64] = [42, 99]) -> Data {
    let bid = wireWords(0x310240cc, 1) + wireLong(351) + wireWords(7201)
    let rounds = [wireWords(0x3aae0528, 1, 500), wireWords(0x0aa021e5, 2, 800, 4, 15)]
    var data = wireWords(0x771a4e66, version, 2_000_000_000, 2_000_010_000) + wireLong(101)
    data += wireVector([bid]) + wireVector(bidders.map(wireLong)) + wireWords(2_000_001_000, 9, 4, 1, 2)
    return data + wireVector(rounds)
}

private func auctionEdgeFinished() -> Data {
    wireWords(0x972dabbf, 3, 7100, 7500) + wireLong(9_007_199_254_740_993) + wireWords(81, 37) + auctionEdgeText("https://fixture.invalid/listed")
}

private func auctionEdgeMyState(_ amount: Int64?, acquired: UInt32, returned: Bool = false) -> Data {
    let bidBit: UInt32 = amount == nil ? 0 : 1
    let returnedBit: UInt32 = returned ? 2 : 0
    var data = wireWords(0x2eeed1c4, bidBit | returnedBit)
    if let amount {
        data += wireLong(amount) + wireWords(7201) + wireLong(101) + auctionEdgePeer(42)
    }
    return data + wireWords(acquired)
}

private func auctionEdgeState(_ id: Int64, state: Data, mine: Data, users: [Data] = [], valid: Bool = true) -> Data {
    wireWords(0x6b39f4ec) + auctionEdgeAuctionGift(id, valid: valid) + state + mine + wireWords(5000) + wireVector(users) + wireVector([])
}

private func auctionEdgeStateRequest(_ id: Int64, version: UInt32) -> Data {
    wireWords(0x5c9ff4d6, 0x02e16c98) + wireLong(id) + wireWords(version)
}

private func auctionEdgeActive(_ id: Int64, state: Data, mine: Data, valid: Bool = true) -> Data {
    wireWords(0xd31bc45d) + auctionEdgeAuctionGift(id, valid: valid) + state + mine
}

final class AuctionEdgesContracts: OfflineAccountCase {
    private struct CollectionStorage: Codable {
        let collections: [StarGiftCollection]
    }

    private func collectionKey(_ peer: PeerId) -> ItemCacheEntryId {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: peer.toInt64())
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileGiftsCollections, key: key)
    }

    private func cachedCollections(_ account: Account, peer: PeerId = PeerId(41)) throws -> [StarGiftCollection] {
        let key = collectionKey(peer)
        return try XCTUnwrap(first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(CollectionStorage.self) })).collections
    }

    func testCollectionReloadUsesOrderedCacheHashAndRefreshesStoredEntries() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let storage = CollectionStorage(collections: [
                .init(id: 9, title: "Cached A", icon: nil, count: 2, hash: 11),
                .init(id: 7, title: "Cached B", icon: nil, count: 1, hash: 19)
            ])
            let entry = try XCTUnwrap(CodableEntry(storage))
            let key = collectionKey(peer)
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: entry) })

            let method = "payments.getStarGiftCollections"
            let replies: [ScriptedEngine.Reply] = [
                .value(wireWords(0xa0ba4f17)),
                .value(auctionEdgeCollections([
                    auctionEdgeCollection(1, title: "Fresh A", count: 3, hash: 23, icon: 901),
                    auctionEdgeCollection(4, title: "Fresh B", count: 8, hash: 7)
                ])),
                .error("COLLECTION_LOAD_REJECTED"),
                .value(wireWords(0xa0ba4f17))
            ]
            let requests = replies.indices.map { expectation(description: "Collection load \($0)") }
            let counter = Atomic<Int>(value: 0)
            transport.route(method) { _ in
                let index = counter.with { $0 }
                _ = counter.modify { $0 + 1 }
                guard replies.indices.contains(index) else { return .error("UNEXPECTED_REQUEST") }
                requests[index].fulfill()
                return replies[index]
            }
            let context = ProfileGiftsCollectionsContext(account: account, peerId: peer, allGiftsContext: nil)
            let warm = try first(context.state |> filter { !$0.isLoading && $0.collections.count == 2 })
            wait(for: [requests[0]], timeout: 5)
            XCTAssertEqual(warm.collections, storage.collections)

            context.reload()
            let fresh = try first(context.state |> filter { !$0.isLoading && $0.collections.first?.id == 1 })
            wait(for: [requests[1]], timeout: 5)
            XCTAssertEqual(fresh.collections.map(\.id), [1, 4])
            XCTAssertEqual(fresh.collections.map(\.title), ["Fresh A", "Fresh B"])
            XCTAssertEqual(fresh.collections.map(\.count), [3, 8])
            XCTAssertEqual(fresh.collections.map(\.hash), [23, 7])
            XCTAssertEqual(fresh.collections.first?.icon?.fileId.id, 901)
            XCTAssertNil(fresh.collections.last?.icon)
            XCTAssertEqual(try cachedCollections(account), fresh.collections)

            context.reload()
            let failed = try first(context.state |> filter { !$0.isLoading && $0.collections.isEmpty })
            wait(for: [requests[2]], timeout: 5)
            XCTAssertEqual(failed.collections, [])
            XCTAssertEqual(try cachedCollections(account), [])

            context.reload()
            wait(for: [requests[3]], timeout: 5)
            XCTAssertEqual(try first(context.state |> filter { !$0.isLoading }).collections, [])
            let payloads: [Data] = [
                auctionEdgeCollectionsRequest(hash: 222_890), auctionEdgeCollectionsRequest(hash: 222_890),
                auctionEdgeCollectionsRequest(hash: 466_010), auctionEdgeCollectionsRequest(hash: 0)
            ]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    private func collectionGift(_ id: Int64, reference: StarGiftReference?, pinned: Bool, collections: [Int32]? = nil) -> ProfileGiftsContext.State.StarGift {
        let gift = StarGift.UniqueGift(id: id, giftId: 21, title: "Fixture", number: 12, slug: "gift-\(id)", owner: nil, attributes: [],
            availability: .init(issued: 7, total: 70), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
            valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        return ProfileGiftsContext.State.StarGift(gift: .unique(gift), reference: reference, fromPeer: nil, date: 7200, text: nil, entities: nil, nameHidden: false,
            savedToProfile: true, pinnedToTop: pinned, convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil,
            canTransferDate: nil, canResaleDate: nil, collectionIds: collections, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil,
            number: 12, isRefunded: false, canCraftAt: nil)
    }

    func testCollectionGiftMutationsCompactReferencesAndUpdateTheChildCache() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let list = "payments.getStarGiftCollections"
            let create = "payments.createStarGiftCollection"
            let update = "payments.updateStarGiftCollection"
            let saved = "payments.getSavedStarGifts"
            let firstGift = StarGiftReference.peer(peerId: peer, id: 301)
            let secondGift = StarGiftReference.peer(peerId: peer, id: 302)
            let newGift = StarGiftReference.slug(slug: "incoming")
            let missingRef = StarGiftReference.peer(peerId: PeerId(99), id: 302)
            let initial = [
                collectionGift(81, reference: firstGift, pinned: true),
                collectionGift(82, reference: nil, pinned: true),
                collectionGift(83, reference: missingRef, pinned: false)
            ]
            transport.enqueue(list, [.value(auctionEdgeCollections([auctionEdgeCollection(5, title: "Before", count: 0, hash: 3)]))])
            transport.enqueue(create, [.value(auctionEdgeCollection(19, title: "Created", count: 1, hash: 78)), .error("CREATE_REJECTED")])
            transport.enqueue(saved, [.value(auctionEdgeSavedPage([
                auctionEdgeSavedGift(301, gift: 81, slug: "old"),
                auctionEdgeSavedGift(302, gift: 82, slug: "keep")
            ]))])
            transport.enqueue(update, [
                .value(auctionEdgeCollection(19, title: "Updated", count: 2, hash: 91)),
                .value(auctionEdgeCollection(19, title: "Updated", count: 3, hash: 92)),
                .value(auctionEdgeCollection(19, title: "Updated", count: 2, hash: 93)),
                .value(auctionEdgeCollection(19, title: "Updated", count: 2, hash: 94)),
                .error("RENAME_REJECTED")
            ])
            let context = ProfileGiftsCollectionsContext(account: account, peerId: peer, allGiftsContext: nil)
            _ = try first(context.state |> filter { $0.collections.map(\.id) == [5] })
            let created = try XCTUnwrap(first(context.createCollection(title: "Created", starGifts: initial)))
            XCTAssertEqual(created.id, 19)
            XCTAssertEqual(created.count, 1)
            XCTAssertEqual(try first(context.state).collections.map(\.id), [5, 19])
            XCTAssertNil(try first(context.createCollection(title: "Rejected", starGifts: [])))
            let cacheKey = giftsEntryId(peerId: peer, collectionId: 19)
            let creationCache = try XCTUnwrap(first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheKey)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(creationCache.count, 3)
            XCTAssertEqual(creationCache.gifts.map(\.pinnedToTop), [false, false, false])
            XCTAssertEqual(creationCache.gifts.map(\.reference), [firstGift, nil, missingRef])

            let child = context.giftsContextForCollection(id: 19)
            XCTAssertTrue(child === context.giftsContextForCollection(id: 19))
            let starting = try first(child.state |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(starting.gifts.map(\.reference), [firstGift, secondGift])
            let incoming = collectionGift(84, reference: newGift, pinned: false, collections: [88])
            let actions: [ProfileGiftsCollectionsContext.UpdateAction] = [
                .updateTitle("Early"), .updateTitle("Updated"), .addGifts([incoming]),
                .removeGifts([firstGift, missingRef]), .reorderGifts([secondGift, missingRef, newGift])
            ]
            let modified = try XCTUnwrap(first(context.updateCollection(id: 19, actions: actions)))
            XCTAssertEqual(modified.title, "Updated")
            XCTAssertEqual(modified.hash, 91)
            let changed = try first(child.state |> filter { $0.gifts.map(\.reference) == [secondGift, newGift] })
            XCTAssertEqual(changed.gifts.last?.collectionIds, [88, 19])
            XCTAssertEqual(try first(context.state).collections.last, modified)

            XCTAssertEqual(try first(context.addGifts(id: 19, gifts: [collectionGift(85, reference: .slug(slug: "extra"), pinned: false)]))?.hash, 92)
            XCTAssertEqual(try first(context.removeGifts(id: 19, gifts: [.slug(slug: "extra")]))?.hash, 93)
            XCTAssertEqual(try first(context.reorderGifts(id: 19, gifts: [newGift, secondGift]))?.hash, 94)
            XCTAssertNil(try first(context.renameCollection(id: 19, title: "Rejected")))
            let final = try first(child.state |> filter { $0.gifts.map(\.reference) == [newGift, secondGift] })
            XCTAssertEqual(final.gifts.first?.collectionIds, [88, 19])
            XCTAssertEqual(try cachedCollections(account).map(\.hash), [3, 94])

            let createPrefix = wireWords(0x1f4a0e87) + auctionEdgeInputPeer(41)
            let createPayloads: [Data] = [
                createPrefix + auctionEdgeText("Created") + wireVector([auctionEdgeSavedReference(301)]),
                createPrefix + auctionEdgeText("Rejected") + wireVector([])
            ]
            func updatePrefix(_ flags: UInt32) -> Data { wireWords(0x4fddbee7, flags) + auctionEdgeInputPeer(41) + wireWords(19) }
            let combined = updatePrefix(15) + auctionEdgeText("Updated") + wireVector([auctionEdgeSavedReference(301)])
                + wireVector([auctionEdgeSlug("incoming")]) + wireVector([auctionEdgeSavedReference(302), auctionEdgeSlug("incoming")])
            let updatePayloads: [Data] = [
                combined,
                updatePrefix(4) + wireVector([auctionEdgeSlug("extra")]),
                updatePrefix(2) + wireVector([auctionEdgeSlug("extra")]),
                updatePrefix(8) + wireVector([auctionEdgeSlug("incoming"), auctionEdgeSavedReference(302)]),
                updatePrefix(1) + auctionEdgeText("Rejected")
            ]
            let savedPayloads: [Data] = [wireWords(0xd3f89908, 64) + auctionEdgeInputPeer(41) + wireWords(19) + auctionEdgeText("") + wireWords(36)]
            XCTAssertEqual(transport.payloads(create), createPayloads)
            XCTAssertEqual(transport.payloads(update), updatePayloads)
            XCTAssertEqual(transport.payloads(saved), savedPayloads)
        }
    }

    func testCollectionReorderAndDeletePersistTheirLocalEditsEvenOnServerRefusal() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let list = "payments.getStarGiftCollections"
            let order = "payments.reorderStarGiftCollections"
            let delete = "payments.deleteStarGiftCollection"
            let saved = "payments.getSavedStarGifts"
            transport.enqueue(list, [.value(auctionEdgeCollections([
                auctionEdgeCollection(3, title: "C", count: 0, hash: 3),
                auctionEdgeCollection(1, title: "A", count: 0, hash: 1),
                auctionEdgeCollection(2, title: "B", count: 0, hash: 2)
            ]))])
            transport.enqueue(order, [.value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)), .error("ORDER_REJECTED")])
            transport.enqueue(delete, [.error("DELETE_REJECTED"), .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737))])
            transport.enqueue(saved, [.value(auctionEdgeSavedPage([])), .value(auctionEdgeSavedPage([]))])
            let context = ProfileGiftsCollectionsContext(account: account, peerId: peer, allGiftsContext: nil)
            _ = try first(context.state |> filter { $0.collections.count == 3 })
            let removedContext = context.giftsContextForCollection(id: 3)
            _ = try first(removedContext.state |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })

            XCTAssertFalse(try first(context.reorderCollections(order: [2, 88, 3, 1])))
            XCTAssertEqual(try first(context.state).collections.map { $0.id }, [2, 3, 1])
            XCTAssertEqual(try cachedCollections(account).map { $0.id }, [2, 3, 1])
            XCTAssertTrue(try first(context.reorderCollections(order: [3, 1, 2])))
            XCTAssertFalse(try first(context.reorderCollections(order: [3, 2])))
            XCTAssertEqual(try first(context.state).collections.map { $0.id }, [3, 2])

            XCTAssertFalse(try first(context.deleteCollection(id: 3)))
            XCTAssertEqual(try first(context.state).collections.map { $0.id }, [2])
            XCTAssertEqual(try cachedCollections(account).map { $0.id }, [2])
            let recreated = context.giftsContextForCollection(id: 3)
            XCTAssertFalse(recreated === removedContext)
            _ = try first(recreated.state |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertTrue(try first(context.deleteCollection(id: 2)))
            XCTAssertFalse(try first(context.deleteCollection(id: 88)))
            XCTAssertEqual(try first(context.state).collections, [])
            XCTAssertEqual(try cachedCollections(account), [])

            let missing = ProfileGiftsCollectionsContext(account: account, peerId: PeerId(99), allGiftsContext: nil)
            _ = try first(missing.state |> filter { !$0.isLoading })
            XCTAssertFalse(try first(missing.reorderCollections(order: [3])))
            XCTAssertFalse(try first(missing.deleteCollection(id: 3)))
            XCTAssertNil(try first(missing.createCollection(title: "Unresolved", starGifts: [])))
            XCTAssertNil(try first(missing.updateCollection(id: 3, actions: [.updateTitle("Unresolved")])))

            let orderPrefix = wireWords(0xc32af4cc) + auctionEdgeInputPeer(41)
            let orders: [[UInt32]] = [[2, 88, 3, 1], [3, 1, 2], [3, 2]]
            let orderPayloads: [Data] = orders.map { orderPrefix + wireVector($0.map { wireWords($0) }) }
            let deletePayloads: [Data] = [3, 2, 88].map { wireWords(0xad5648e8) + auctionEdgeInputPeer(41) + wireWords($0) }
            let savedPayloads: [Data] = Array(repeating: wireWords(0xd3f89908, 64) + auctionEdgeInputPeer(41) + wireWords(3) + auctionEdgeText("") + wireWords(36), count: 2)
            let missingPayloads: [Data] = []
            XCTAssertEqual(transport.payloads(order), orderPayloads)
            XCTAssertEqual(transport.payloads(delete), deletePayloads)
            XCTAssertEqual(transport.payloads(saved), savedPayloads)
            XCTAssertEqual(transport.payloads(list), [auctionEdgeCollectionsRequest(hash: 0)])
            XCTAssertEqual(transport.payloads("payments.createStarGiftCollection"), missingPayloads)
            XCTAssertEqual(transport.payloads("payments.updateStarGiftCollection"), missingPayloads)
        }
    }

    func testAuctionRejectsOlderVersionsAndRefreshesMyStateOnNotModified() throws {
        try withAccount { account, transport in
            let method = "payments.getStarGiftAuctionState"
            let gift = collectionGift(91, reference: nil, pinned: false).gift
            let bidder = auctionEdgeUser(42, name: "Bidder")
            transport.enqueue(method, [
                .value(auctionEdgeState(21, state: auctionEdgeOngoing(version: 7), mine: auctionEdgeMyState(140, acquired: 1), users: [bidder])),
                .value(auctionEdgeState(21, state: auctionEdgeOngoing(version: 3, bidders: []), mine: auctionEdgeMyState(143, acquired: 2))),
                .value(auctionEdgeState(21, state: wireWords(0xfe333952), mine: auctionEdgeMyState(nil, acquired: 3, returned: true))),
                .value(auctionEdgeState(21, state: auctionEdgeFinished(), mine: auctionEdgeMyState(151, acquired: 4)))
            ])
            let finishedRefresh = expectation(description: "Finished auction reload requested")
            transport.route(method) { _ in
                finishedRefresh.fulfill()
                return .value(auctionEdgeState(21, state: auctionEdgeOngoing(version: 13), mine: auctionEdgeMyState(180, acquired: 5), valid: false))
            }
            let context = GiftAuctionContext(account: account, gift: gift)
            let initial = try XCTUnwrap(first(context.state |> filter { $0?.myState.acquiredCount == 1 }))
            XCTAssertTrue(context.isActive)
            XCTAssertTrue(context.isUpcoming)
            XCTAssertFalse(context.isFinished)
            XCTAssertEqual(context.currentBidPeerId, PeerId(42))
            XCTAssertEqual(initial.gift, gift)
            guard case let .ongoing(version, start, end, minimum, bids, bidders, next, remaining, round, total, rounds, last) = initial.auctionState else {
                return XCTFail("Expected an ongoing auction")
            }
            XCTAssertEqual([version, start, end, next, remaining, round, total, last], [7, 2_000_000_000, 2_000_010_000, 2_000_001_000, 4, 1, 2, 9])
            XCTAssertEqual(minimum, 101)
            XCTAssertEqual(bids, [.init(position: 1, amount: 351, date: 7201)])
            XCTAssertEqual(bidders.map { $0.id }, [PeerId(42)])
            XCTAssertEqual(rounds.map { $0.num }, [1, 2])
            XCTAssertEqual(rounds.map { $0.duration }, [500, 800])
            XCTAssertEqual(rounds, [.generic(num: 1, duration: 500), .extendable(num: 2, duration: 800, extendTop: 4, extendWindow: 15)])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(42)) as? TelegramUser)?.firstName }), "Bidder")

            context.load()
            let stale = try XCTUnwrap(first(context.state |> filter { $0?.myState.acquiredCount == 2 }))
            XCTAssertEqual(stale.auctionState, initial.auctionState)
            XCTAssertEqual(stale.myState.bidAmount, 143)
            context.load()
            let unchanged = try XCTUnwrap(first(context.state |> filter { $0?.myState.isReturned == true }))
            XCTAssertEqual(unchanged.auctionState, initial.auctionState)
            XCTAssertEqual(unchanged.myState.acquiredCount, 3)
            XCTAssertNil(unchanged.myState.bidAmount)
            XCTAssertNil(context.currentBidPeerId)
            XCTAssertFalse(context.isActive)

            context.load()
            let finished = try XCTUnwrap(first(context.state |> filter { $0?.myState.acquiredCount == 4 }))
            XCTAssertEqual(finished.auctionState, .finished(startDate: 7100, endDate: 7500, averagePrice: 9_007_199_254_740_993, listedCount: 81,
                fragmentListedCount: 37, fragmentListedUrl: "https://fixture.invalid/listed"))
            XCTAssertTrue(context.isFinished)
            XCTAssertFalse(context.isActive)
            XCTAssertFalse(context.isUpcoming)
            XCTAssertNil(context.currentBidPeerId)

            context.load()
            wait(for: [finishedRefresh], timeout: 5)
            XCTAssertEqual(try first(context.state), finished)
            let payloads: [Data] = [0, 7, 7, 7, 0].map { auctionEdgeStateRequest(21, version: $0) }
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testAcquiredAuctionGiftsResolvePeersAndKeepOptionalMessageAndNumberDistinct() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let method = "payments.getStarGiftAuctionAcquiredGifts"
            let id: Int64 = 9_007_199_254_740_997
            func acquired(_ peer: Data, flags: UInt32, amount: Int64, position: UInt32) -> Data {
                wireWords(0x42b00348, flags) + peer + wireWords(7240) + wireLong(amount) + wireWords(2, position)
            }
            let note = wireWords(0x751f3146) + auctionEdgeText("Auction prize") + wireVector([wireWords(0xbd610bc9, 0, 7)])
            let rich = acquired(auctionEdgePeer(42), flags: 7, amount: 9_007_199_254_740_993, position: 3) + note + wireWords(14)
            let minimal = acquired(auctionEdgePeer(441, group: true), flags: 0, amount: 58, position: 1)
            let unresolved = acquired(auctionEdgePeer(99), flags: 0, amount: 55, position: 9)
            let page = wireWords(0x7d5bd1f0) + wireVector([rich, unresolved, minimal])
                + wireVector([auctionEdgeUser(42, name: "Winner")]) + wireVector([auctionEdgeGroup(441, title: "Winners Group")])
            transport.enqueue(method, [.value(page), .error("ACQUIRED_REJECTED"), .value(wireWords(0x7d5bd1f0) + wireVector([]) + wireVector([]) + wireVector([]))])
            let result = try first(payments.getGiftAuctionAcquiredGifts(giftId: id))
            XCTAssertEqual(result.count, 2)
            let winner = try XCTUnwrap(result.first)
            XCTAssertEqual(winner.peer.id, PeerId(42))
            XCTAssertTrue(winner.nameHidden)
            XCTAssertEqual(winner.date, 7240)
            XCTAssertEqual(winner.bidAmount, 9_007_199_254_740_993)
            XCTAssertEqual(winner.round, 2)
            XCTAssertEqual(winner.position, 3)
            XCTAssertEqual(winner.text, "Auction prize")
            XCTAssertEqual(winner.entities, [.init(range: 0..<7, type: .Bold)])
            XCTAssertEqual(winner.number, 14)

            let group = try XCTUnwrap(result.last)
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(441))
            XCTAssertEqual(group.peer.id, groupId)
            XCTAssertEqual(group.bidAmount, 58)
            XCTAssertEqual(group.position, 1)
            XCTAssertFalse(group.nameHidden)
            XCTAssertNil(group.text)
            XCTAssertNil(group.entities)
            XCTAssertNil(group.number)
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(42)) as? TelegramUser)?.firstName }), "Winner")
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(groupId) as? TelegramGroup)?.title }), "Winners Group")
            XCTAssertTrue(try first(payments.getGiftAuctionAcquiredGifts(giftId: id)).isEmpty)
            XCTAssertTrue(try first(payments.getGiftAuctionAcquiredGifts(giftId: id)).isEmpty)
            let payloads: [Data] = Array(repeating: wireWords(0x6ba2cbec) + wireLong(id), count: 3)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testAuctionManagerKeepsContextIdentityAndPublishesOnlySortedActiveBids() throws {
        try withAccount { account, transport in
            let active = "payments.getStarGiftActiveAuctions"
            let state = "payments.getStarGiftAuctionState"
            let bidder = auctionEdgeUser(42, name: "Top Bidder")
            func activePage(_ contexts: [Data]) -> Data {
                wireWords(0xaef6abbc) + wireVector(contexts) + wireVector([bidder]) + wireVector([])
            }
            let initial = activePage([
                auctionEdgeActive(33, state: auctionEdgeOngoing(version: 4), mine: auctionEdgeMyState(130, acquired: 1)),
                auctionEdgeActive(21, state: auctionEdgeOngoing(version: 7), mine: auctionEdgeMyState(120, acquired: 2)),
                auctionEdgeActive(44, state: auctionEdgeOngoing(version: 6), mine: auctionEdgeMyState(nil, acquired: 0)),
                auctionEdgeActive(55, state: auctionEdgeFinished(), mine: auctionEdgeMyState(300, acquired: 7)),
                auctionEdgeActive(66, state: auctionEdgeOngoing(version: 5), mine: auctionEdgeMyState(400, acquired: 9), valid: false)
            ])
            let expanded = activePage([
                auctionEdgeActive(33, state: auctionEdgeOngoing(version: 14), mine: auctionEdgeMyState(500, acquired: 8)),
                auctionEdgeActive(61, state: auctionEdgeOngoing(version: 11), mine: auctionEdgeMyState(215, acquired: 3))
            ])
            let activeReplies: [ScriptedEngine.Reply] = [.value(initial), .value(wireWords(0xdb33dad0)), .value(expanded)]
            let activeRequests = activeReplies.indices.map { expectation(description: "Active auction page \($0)") }
            let loaded = Atomic<Int>(value: 0)
            transport.route(active) { _ in
                let index = loaded.with { $0 }
                _ = loaded.modify { $0 + 1 }
                guard activeReplies.indices.contains(index) else { return .error("UNEXPECTED_ACTIVE_PAGE") }
                activeRequests[index].fulfill()
                return activeReplies[index]
            }
            let stateRequests = expectation(description: "Expected auction state lookups")
            stateRequests.expectedFulfillmentCount = 10
            let slug = wireWords(0x5c9ff4d6, 0x7ab58308) + auctionEdgeText("new-auction") + wireWords(0)
            transport.route(state) { payload in
                stateRequests.fulfill()
                if payload == slug {
                    return .value(auctionEdgeState(71, state: auctionEdgeOngoing(version: 12), mine: auctionEdgeMyState(230, acquired: 2)))
                }
                return .error("NO_STATE_REFRESH")
            }
            let manager = GiftAuctionsManager(account: account)
            let auctions = try first(manager.state |> filter { $0.count == 2 })
            wait(for: [activeRequests[0]], timeout: 5)
            XCTAssertEqual(auctions.map { $0.gift.giftId }, [21, 33])
            XCTAssertEqual(auctions.map { $0.myState.bidAmount }, [120, 130])
            let firstContext = try XCTUnwrap(first(manager.auctionContext(for: .giftId(21))))
            let secondContext = try XCTUnwrap(first(manager.auctionContext(for: .giftId(33))))
            let noBid = try XCTUnwrap(first(manager.auctionContext(for: .giftId(44))))
            let finished = try XCTUnwrap(first(manager.auctionContext(for: .giftId(55))))
            XCTAssertFalse(noBid.isActive)
            XCTAssertTrue(finished.isFinished)

            manager.reload()
            wait(for: [activeRequests[1]], timeout: 5)
            XCTAssertTrue(secondContext === (try first(manager.auctionContext(for: .giftId(33)))))
            XCTAssertEqual(try first(manager.state).map { $0.gift.giftId }, [21, 33])
            manager.reload()
            let extra = try first(manager.state |> filter { $0.count == 3 })
            XCTAssertEqual(extra.map { $0.gift.giftId }, [21, 33, 61])
            XCTAssertEqual(extra.map { $0.myState.bidAmount }, [120, 130, 215])
            XCTAssertTrue(secondContext === (try first(manager.auctionContext(for: .giftId(33)))))
            wait(for: [activeRequests[2]], timeout: 5)

            let fetched = try XCTUnwrap(first(manager.auctionContext(for: .slug("new-auction"))))
            XCTAssertEqual(fetched.gift.giftId, 71)
            XCTAssertTrue(fetched === (try first(manager.auctionContext(for: .giftId(71)))))
            let expandedState = try first(manager.state |> filter { $0.count == 4 })
            XCTAssertEqual(expandedState.map { $0.gift.giftId }, [21, 33, 61, 71])
            let fetchedState = try XCTUnwrap(first(fetched.state))
            var withoutBid = fetchedState.myState
            withoutBid.bidAmount = nil
            let replacement = GiftAuctionContext(account: account, gift: fetched.gift, initialAuctionState: fetchedState.auctionState, initialMyState: withoutBid, initialTimeout: nil)
            manager.storeAuctionContext(auctionContext: replacement)
            let replacedState = try first(manager.state |> filter { $0.count == 3 })
            XCTAssertEqual(replacedState.map { $0.gift.giftId }, [21, 33, 61])
            XCTAssertTrue(replacement === (try first(manager.auctionContext(for: .giftId(71)))))

            firstContext.updateAuctionState(.finished(startDate: 7200, endDate: 7250, averagePrice: 127, listedCount: nil, fragmentListedCount: nil, fragmentListedUrl: nil))
            let remaining = try first(manager.state |> filter { $0.count == 2 })
            XCTAssertEqual(remaining.map { $0.gift.giftId }, [33, 61])
            let secondState = try XCTUnwrap(first(secondContext.state))
            var cleared = secondState.myState
            cleared.bidAmount = nil
            secondContext.updateMyState(cleared)
            let last = try first(manager.state |> filter { $0.count == 1 })
            XCTAssertEqual(last.map { $0.gift.giftId }, [61])
            XCTAssertNil(try first(manager.auctionContext(for: .giftId(991))))

            wait(for: [stateRequests], timeout: 5)
            let activePayloads: [Data] = Array(repeating: wireWords(0xa5d0514d) + wireLong(0), count: 3)
            let statePayloads: [Data] = [
                auctionEdgeStateRequest(21, version: 7), auctionEdgeStateRequest(33, version: 4),
                auctionEdgeStateRequest(44, version: 6), auctionEdgeStateRequest(55, version: 0),
                auctionEdgeStateRequest(33, version: 14), auctionEdgeStateRequest(61, version: 11),
                slug, auctionEdgeStateRequest(71, version: 12), auctionEdgeStateRequest(71, version: 12),
                auctionEdgeStateRequest(991, version: 0)
            ]
            XCTAssertEqual(transport.payloads(active), activePayloads)
            let observedState = transport.payloads(state).sorted { $0.lexicographicallyPrecedes($1) }
            let expectedState = statePayloads.sorted { $0.lexicographicallyPrecedes($1) }
            XCTAssertEqual(observedState, expectedState)
        }
    }
}
