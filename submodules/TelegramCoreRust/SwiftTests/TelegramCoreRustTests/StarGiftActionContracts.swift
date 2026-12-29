import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func actionGiftString(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func actionGiftPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func actionGiftReference(_ id: Int64, owner: Int64 = 41) -> Data {
    wireWords(0xf101aa7f) + actionGiftPeer(owner) + wireLong(id)
}

private func actionGiftBackdrop(_ id: UInt32) -> Data {
    wireWords(0x9f2504e4) + actionGiftString("Backdrop") + wireWords(id, 1, 2, 3, 4, 0x36437737, 64)
}

private func actionUniqueGift(_ id: Int64, slug: String, flags: UInt32 = 0, owner: Int64? = nil, price: Int64? = nil, ton: Bool = false) -> Data {
    let ownerFlag: UInt32 = owner == nil ? 0 : 1
    let priceFlag: UInt32 = price == nil ? 0 : 16
    var data = wireWords(0xc6f3afb3, flags | ownerFlag | priceFlag)
    data += wireLong(id) + wireLong(21) + actionGiftString("Fixture Gift") + actionGiftString(slug) + wireWords(41)
    if let owner { data += wireWords(0x59511722) + wireLong(owner) }
    data += wireVector([actionGiftBackdrop(7)]) + wireWords(20, 70)
    if let price {
        let amount = ton ? wireWords(0x74aee3e0) + wireLong(price) : wireWords(0xbbb6b4a3) + wireLong(price) + wireWords(0)
        data += wireVector([amount])
    }
    return data
}

private func actionGiftSlug(_ gift: StarGift) -> String? {
    if case let .unique(unique) = gift { return unique.slug }
    return nil
}

private func actionSavedGift(_ gift: Data, id: Int64, date: UInt32, flags: UInt32 = 0, sender: Int64 = 42) -> Data {
    var data = wireWords(0x41df43fc, flags | 0x80e, 0x59511722) + wireLong(sender) + wireWords(date)
    data += gift + wireWords(0x751f3146) + actionGiftString("Gift note") + wireVector([wireWords(0xbd610bc9, 0, 4)])
    return data + wireWords(78) + wireLong(id)
}

private func actionSavedPage(_ gifts: [Data], count: UInt32, offset: String? = nil, notifications: Bool? = nil) -> Data {
    let offsetFlag: UInt32 = offset == nil ? 0 : 1
    let notificationsFlag: UInt32 = notifications == nil ? 0 : 2
    var data = wireWords(0x95f389b1, offsetFlag | notificationsFlag, count)
    if let notifications { data += wireWords(notifications ? 0x997275b5 : 0xbc799737) }
    data += wireVector(gifts)
    if let offset { data += actionGiftString(offset) }
    return data + wireVector([]) + wireVector([])
}

private func actionProfileRequest(flags: UInt32, offset: String, collection: UInt32? = nil, limit: UInt32 = 3) -> Data {
    var data = wireWords(0xd3f89908, flags) + actionGiftPeer(41)
    if let collection { data += wireWords(collection) }
    return data + actionGiftString(offset) + wireWords(limit)
}

final class StarGiftActionContracts: OfflineAccountCase {
    func testProfilePaginatesThenFiltersSortsAndReloadsFromTheBeginning() throws {
        try withAccount { account, transport in
            try seedUsers([41, 42], in: account)
            let peer = PeerId(41)
            let method = "payments.getSavedStarGifts"
            let firstGift = actionSavedGift(actionUniqueGift(91, slug: "first"), id: 301, date: 7250)
            let secondGift = actionSavedGift(actionUniqueGift(92, slug: "second"), id: 302, date: 7240, flags: 32)
            let thirdGift = actionSavedGift(actionUniqueGift(93, slug: "third"), id: 303, date: 7230)
            transport.enqueue(method, [
                .value(actionSavedPage([firstGift], count: 3, offset: "next", notifications: true)),
                .value(actionSavedPage([secondGift, thirdGift], count: 2, offset: "unused", notifications: false)),
                .value(actionSavedPage([thirdGift], count: 1, notifications: true)),
                .value(actionSavedPage([firstGift], count: 1, notifications: false)),
                .error("PROFILE_PAGE_REJECTED")
            ])
            let context = ProfileGiftsContext(account: account, peerId: peer, collectionId: 23, limit: 3)
            let preview = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: true, nextOffset: "next") })
            XCTAssertEqual(preview.count, 3)
            XCTAssertEqual(preview.notificationsEnabled, true)
            let firstGiftModel = try XCTUnwrap(preview.gifts.first)
            XCTAssertEqual(firstGiftModel.reference, .peer(peerId: peer, id: 301))
            XCTAssertEqual(firstGiftModel.fromPeer?.id, PeerId(42))
            XCTAssertEqual(firstGiftModel.date, 7250)
            XCTAssertEqual(firstGiftModel.text, "Gift note")
            XCTAssertEqual(firstGiftModel.entities, [.init(range: 0..<4, type: .Bold)])
            XCTAssertTrue(firstGiftModel.savedToProfile)
            XCTAssertEqual(preview.filteredGifts, preview.gifts)

            context.loadMore()
            let page = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: "unused") })
            let initialReferences: [StarGiftReference?] = [.peer(peerId: peer, id: 301), .peer(peerId: peer, id: 302), .peer(peerId: peer, id: 303)]
            XCTAssertEqual(page.gifts.map(\.reference), initialReferences)
            XCTAssertEqual(page.count, 3)
            XCTAssertEqual(page.notificationsEnabled, false)
            XCTAssertEqual(page.gifts.map(\.savedToProfile), [true, false, true])
            let cacheKey = giftsEntryId(peerId: peer, collectionId: 23)
            let cached = try XCTUnwrap(first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheKey)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(cached.gifts.map(\.reference), [initialReferences[0]])
            XCTAssertEqual(cached.count, 3)

            context.loadMore()
            let selected: ProfileGiftsContext.Filters = [.unique, .displayed]
            context.updateFilter(selected)
            let filtered = try first(context.state |> filter { $0.filter == selected && $0.count == 1 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(filtered.filteredGifts.map(\.reference), [initialReferences[2]])
            XCTAssertEqual(filtered.gifts.map(\.reference), initialReferences)
            XCTAssertEqual(filtered.notificationsEnabled, true)

            context.updateSorting(.value)
            let sorted = try first(context.state |> filter { $0.sorting == .value && $0.filteredGifts.map(\.reference) == [initialReferences[0]] })
            XCTAssertEqual(sorted.count, 1)
            XCTAssertEqual(sorted.notificationsEnabled, false)
            context.updateFilter(selected)
            context.updateSorting(.value)
            context.reload()
            let rejected = try first(context.state |> filter { $0.count == 0 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(rejected.filter, selected)
            XCTAssertEqual(rejected.sorting, .value)
            XCTAssertEqual(rejected.filteredGifts, [])
            XCTAssertNil(rejected.notificationsEnabled)
            let payloads: [Data] = [
                actionProfileRequest(flags: 64, offset: "", collection: 23),
                actionProfileRequest(flags: 64, offset: "next", collection: 23),
                actionProfileRequest(flags: 453, offset: "", collection: 23),
                actionProfileRequest(flags: 485, offset: "", collection: 23),
                actionProfileRequest(flags: 485, offset: "", collection: 23)
            ]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testProfileActionsReorderPinHiddenGiftAndReconcileLocalCache() throws {
        try withAccount { account, transport in
            try seedUsers([41, 42], in: account)
            let peer = PeerId(41)
            let refs: [StarGiftReference] = [301, 302, 303].map { .peer(peerId: peer, id: $0) }
            let method = "payments.getSavedStarGifts"
            let first = actionSavedGift(actionUniqueGift(91, slug: "first"), id: 301, date: 7250, flags: 4096)
            let hidden = actionSavedGift(actionUniqueGift(92, slug: "hidden"), id: 302, date: 7240, flags: 32)
            let third = actionSavedGift(actionUniqueGift(93, slug: "third"), id: 303, date: 7230)
            let pinned = actionSavedGift(actionUniqueGift(92, slug: "hidden"), id: 302, date: 7240, flags: 4096)
            transport.enqueue(method, [
                .value(actionSavedPage([first, hidden, third], count: 3)),
                .value(actionSavedPage([first, pinned, third], count: 3, notifications: true))
            ])
            transport.enqueue("payments.saveStarGift", [.value(wireWords(0x997275b5))])
            transport.enqueue("payments.toggleStarGiftsPinnedToTop", [.value(wireWords(0x997275b5))])
            let notificationsRequested = expectation(description: "Notification update requested")
            transport.route("payments.toggleChatStarGiftNotifications") { _ in
                notificationsRequested.fulfill()
                return .value(wireWords(0x997275b5))
            }

            let context = ProfileGiftsContext(account: account, peerId: peer, limit: 3)
            let initial = try self.first(context.state |> filter { $0.gifts.count == 3 })
            XCTAssertEqual(initial.gifts.map(\.reference), refs.map(Optional.some))
            XCTAssertEqual(initial.gifts.map(\.pinnedToTop), [true, false, false])

            context.reorderStarGifts(references: [refs[2], refs[0], .slug(slug: "absent")])
            let reordered = try self.first(context.state |> filter { $0.gifts.first?.reference == refs[2] })
            XCTAssertEqual(reordered.gifts.map(\.reference), [refs[2], refs[0], refs[1]])
            let cacheKey = giftsEntryId(peerId: peer, collectionId: nil)
            let cached = try XCTUnwrap(self.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheKey)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(cached.gifts.map(\.reference), [refs[2], refs[0], refs[1]])

            context.updateStarGiftPinnedToTop(reference: refs[1], pinnedToTop: true)
            let reconciled = try self.first(context.state |> filter { $0.notificationsEnabled == true })
            XCTAssertEqual(reconciled.gifts.map(\.reference), refs.map(Optional.some))
            XCTAssertEqual(reconciled.gifts.map(\.pinnedToTop), [true, true, false])
            XCTAssertEqual(reconciled.gifts.map(\.savedToProfile), [true, true, true])
            let expectedSave: [Data] = [wireWords(0x2a2a697c, 0) + actionGiftReference(302)]
            let expectedPin: [Data] = [wireWords(0x1513e7b0) + actionGiftPeer(41) + wireVector([actionGiftReference(301), actionGiftReference(302)])]
            XCTAssertEqual(transport.payloads("payments.saveStarGift"), expectedSave)
            XCTAssertEqual(transport.payloads("payments.toggleStarGiftsPinnedToTop"), expectedPin)

            context.removeStarGifts(references: [.slug(slug: "hidden"), refs[2]])
            let removed = try self.first(context.state |> filter { $0.gifts.count == 1 })
            XCTAssertEqual(removed.gifts.map(\.reference), [refs[0]])
            XCTAssertEqual(removed.count, 1)
            let pruned = try XCTUnwrap(self.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheKey)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(pruned.gifts.map(\.reference), [refs[0]])
            XCTAssertEqual(pruned.count, 1)

            context.insertStarGifts(gifts: [reconciled.gifts[2]], afterPinned: true)
            let inserted = try self.first(context.state |> filter { $0.gifts.count == 2 })
            XCTAssertEqual(inserted.gifts.map(\.reference), [refs[0], refs[2]])
            let insertedCache = try XCTUnwrap(self.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheKey)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(insertedCache.gifts.map(\.reference), [refs[0], refs[2]])
            XCTAssertEqual(insertedCache.count, 2)

            context.toggleStarGiftsNotifications(enabled: false)
            let muted = try self.first(context.state |> filter { $0.notificationsEnabled == false })
            XCTAssertEqual(muted.gifts.map(\.reference), [refs[0], refs[2]])
            wait(for: [notificationsRequested], timeout: 5)
            let payloads: [Data] = [wireWords(0x60eaefa1, 0) + actionGiftPeer(41)]
            XCTAssertEqual(transport.payloads("payments.toggleChatStarGiftNotifications"), payloads)
            let listPayloads: [Data] = Array(repeating: actionProfileRequest(flags: 0, offset: ""), count: 2)
            XCTAssertEqual(transport.payloads(method), listPayloads)
        }
    }

    func testCraftInventoryAppendsRemovesAndResetsAfterAnError() throws {
        try withAccount { account, transport in
            try seedUsers([42], in: account)
            let method = "payments.getCraftStarGifts"
            let firstGift = actionSavedGift(actionUniqueGift(34, slug: "craft-a"), id: 11, date: 7401)
            let secondGift = actionSavedGift(actionUniqueGift(35, slug: "craft-b"), id: 12, date: 7402)
            let thirdGift = actionSavedGift(actionUniqueGift(36, slug: "craft-c"), id: 13, date: 7403)
            transport.enqueue(method, [
                .value(actionSavedPage([firstGift], count: 2, offset: "craft-more")),
                .value(actionSavedPage([secondGift], count: 2)),
                .error("CRAFT_PAGE_REJECTED"),
                .value(actionSavedPage([thirdGift], count: 0))
            ])
            let context = CraftGiftsContext(account: account, giftId: 21, limit: 2)
            let page = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: true, nextOffset: "craft-more") })
            let refs: [StarGiftReference] = [11, 12, 13].map { .peer(peerId: account.peerId, id: $0) }
            XCTAssertEqual(page.gifts.map(\.reference), [refs[0]])
            XCTAssertEqual(page.count, 2)
            context.loadMore()
            let full = try first(context.state |> filter { $0.gifts.count == 2 })
            XCTAssertEqual(full.gifts.map(\.reference), [refs[0], refs[1]])
            XCTAssertEqual(full.dataState, .ready(canLoadMore: false, nextOffset: nil))
            context.loadMore()
            context.removeGifts(references: [refs[0]])
            let removed = try first(context.state |> filter { $0.gifts.map(\.reference) == [refs[1]] })
            XCTAssertEqual(removed.count, 1)
            context.reload()
            let failed = try first(context.state |> filter { $0.count == 0 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(failed.gifts, [])
            context.reload()
            let reloaded = try first(context.state |> filter { $0.gifts.map(\.reference) == [refs[2]] })
            XCTAssertEqual(reloaded.count, 1)
            XCTAssertEqual(reloaded.gifts.first?.fromPeer?.id, PeerId(42))
            XCTAssertEqual(reloaded.dataState, .ready(canLoadMore: false, nextOffset: nil))
            let payloads: [Data] = ["", "craft-more", "", ""].map { wireWords(0xfd05dd00) + wireLong(21) + actionGiftString($0) + wireWords(2) }
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testMarketSkipsFilteredPagesRejectsRepeatedCursorAndReconcilesFilters() throws {
        try withAccount { account, transport in
            let merged = "payments.getResaleStarGiftsMerged"
            let legacy = "payments.getResaleStarGifts"
            let backdrop = wireWords(0x1f01c757, 7)
            let unknownBackdrop = wireWords(0x1f01c757, 8)
            let domestic = actionUniqueGift(91, slug: "domestic", price: 26)
            let fixed = actionUniqueGift(92, slug: "fixed", flags: 0xa0000, price: 31, ton: true)
            let fragment = actionUniqueGift(93, slug: "fragment", flags: 0x20000, price: 41, ton: true)
            let owner = actionUniqueGift(94, slug: "mine", owner: 1000, price: 31)
            let noPrice = actionUniqueGift(95, slug: "not-listed", price: 0)
            let starsOnly = actionUniqueGift(96, slug: "stars-only", price: 29)

            func page(_ gifts: [Data], count: UInt32, offset: String? = nil, hash: Int64? = nil, unlisted: UInt32? = nil) -> Data {
                let offsetBit: UInt32 = offset == nil ? 0 : 1
                let attributesBits: UInt32 = hash == nil ? 0 : 6
                let unlistedBit: UInt32 = unlisted == nil ? 0 : 8
                var data = wireWords(0x4f4956e5, offsetBit | attributesBits | unlistedBit, count) + wireVector(gifts)
                if let offset { data += actionGiftString(offset) }
                if let hash { data += wireVector([actionGiftBackdrop(7)]) + wireLong(hash) }
                data += wireVector([])
                if hash != nil { data += wireVector([wireWords(0x2eb1b658) + backdrop + wireWords(9)]) }
                if let unlisted { data += wireWords(unlisted) }
                return data + wireVector([])
            }

            func mergedPayload(_ flags: UInt32, hash: Int64 = 0, ids: [Int64] = [], attributes: [Data] = [], query: String? = nil, offset: String = "") -> Data {
                var data = wireWords(0x6d2df2ad, flags) + wireLong(hash) + wireVector(ids.map(wireLong))
                if !attributes.isEmpty { data += wireVector(attributes) }
                if let query { data += actionGiftString(query) }
                return data + actionGiftString(offset) + wireWords(36)
            }

            transport.enqueue(merged, [
                .value(page([fragment, owner, noPrice], count: 6, offset: "loop", hash: 109)),
                .value(page([domestic, fixed], count: 6, offset: "loop", unlisted: 17)),
                .value(page([], count: 0, hash: 111)),
                .value(page([domestic, fixed], count: 2)),
                .value(page([domestic, fixed, starsOnly], count: 1)),
                .error("MARKET_REJECTED"),
                .value(page([starsOnly], count: 1, unlisted: 22))
            ])
            transport.enqueue(legacy, [.value(page([starsOnly], count: 1, unlisted: 21))])
            let context = ResaleGiftsContext(account: account, source: .market, forCrafting: false, onchainFixedSalesOnly: true, ownListingsExcluded: true)
            let loaded = try first(context.state |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: "loop") })
            XCTAssertEqual(loaded.gifts.map(actionGiftSlug), ["domestic", "fixed"])
            XCTAssertEqual(loaded.count, 6)
            XCTAssertEqual(loaded.unlistedCount, 17)
            XCTAssertEqual(loaded.attributeCount, [.backdrop(7): 9])
            XCTAssertEqual(loaded.attributes.count, 1)
            context.loadMore()
            XCTAssertFalse(try terminal(context.buyStarGift(slug: "fixed", peerId: PeerId(41))))
            let purchasePayloads: [Data] = []
            XCTAssertEqual(transport.payloads("payments.getPaymentForm"), purchasePayloads)

            guard case let .unique(staleCopy) = try XCTUnwrap(loaded.gifts.first) else { return XCTFail("Expected listed unique gift") }
            context.removeStarGift(gift: .unique(staleCopy.withAttributes([])))
            let pruned = try first(context.state |> filter { $0.count == 5 })
            XCTAssertEqual(pruned.gifts.map(actionGiftSlug), ["fixed"])
            context.updateFilterAttributes([.backdrop(8)])
            let reconciled = try first(context.state |> filter { $0.count == 2 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(reconciled.filterAttributes, [])
            XCTAssertEqual(reconciled.gifts.map(actionGiftSlug), ["fixed"])
            XCTAssertEqual(reconciled.attributeCount, [.backdrop(7): 9])

            context.updateCurrencyFilter([.stars, .fragment])
            let stars = try first(context.state |> filter { $0.currencyFilter == .stars && $0.gifts.map(actionGiftSlug) == ["stars-only"] })
            XCTAssertTrue(stars.starsOnly)
            XCTAssertEqual(stars.attributeCount, [:])
            context.updateGiftIds([21])
            let single = try first(context.state |> filter { $0.giftIds == [21] && $0.unlistedCount == 21 })
            XCTAssertEqual(single.gifts.map(actionGiftSlug), ["stars-only"])

            context.updateSorting(.valueDescending)
            let rejected = try first(context.state |> filter { $0.sorting == .valueDescending && $0.count == 0 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(rejected.gifts, [])
            context.updateQuery("blue")
            let searched = try first(context.state |> filter { $0.query == "blue" && $0.unlistedCount == 22 })
            XCTAssertEqual(searched.gifts.map(actionGiftSlug), ["stars-only"])
            XCTAssertEqual(searched.giftIds, [21])
            let mergedPayloads: [Data] = [
                mergedPayload(3),
                mergedPayload(3, hash: 109, offset: "loop"),
                mergedPayload(11, hash: 109, attributes: [unknownBackdrop]),
                mergedPayload(3, hash: 111),
                mergedPayload(35),
                mergedPayload(51, ids: [21]),
                mergedPayload(179, ids: [21], query: "blue")
            ]
            let legacyPayloads: [Data] = [wireWords(0x7a5fa236, 35) + wireLong(0) + wireLong(21) + actionGiftString("") + wireWords(36)]
            XCTAssertEqual(transport.payloads(merged), mergedPayloads)
            XCTAssertEqual(transport.payloads(legacy), legacyPayloads)
        }
    }

    func testAcceptOnchainGiftUpdatesOnlyEligibleIncomingAction() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let owner = PeerId(41)
            let peer = TelegramEngine(account: account).payments
            let gift = StarGift.UniqueGift(id: 91, giftId: 21, title: "Fixture NFT", number: 98, slug: "accept-fixture", owner: .peerId(owner),
                attributes: [], availability: .init(issued: 8, total: 12), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
            let ton = CurrencyAmount(amount: .init(value: 9_007_199_254_740_993, nanos: 0), currency: .ton)
            let stars = CurrencyAmount(amount: .init(value: 42, nanos: 10), currency: .stars)

            func media(saved: Bool = false, currency: CurrencyAmount, fromOffer: Bool = false) -> TelegramMediaAction {
                TelegramMediaAction(action: .starGiftUnique(gift: .unique(gift), isUpgrade: false, isTransferred: true, savedToProfile: saved,
                    canExportDate: 7300, transferStars: 12, isRefunded: false, isPrepaidUpgrade: false, peerId: owner, senderId: owner, savedId: 212,
                    resaleAmount: currency, canTransferDate: 7400, canResaleDate: 7500, dropOriginalDetailsStars: 13, assigned: true, fromOffer: fromOffer,
                    canCraftAt: 7600, isCrafted: false, text: "Onchain", entities: [.init(range: 0..<7, type: .Bold)], nameHidden: true))
            }

            let ids = (11...17).map { MessageId(peerId: owner, namespace: Namespaces.Message.Cloud, id: Int32($0)) }
            let original = [media(currency: ton), media(currency: ton), media(currency: ton, fromOffer: true), media(currency: stars), media(currency: ton), media(currency: ton)]
            let messages = original.enumerated().map { index, action in
                StoreMessage(id: ids[index], customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7200 + Int32(index),
                    flags: index == 4 ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: owner, text: "", attributes: [], media: [action])
            }
            _ = try first(account.postbox.transaction { $0.addMessages(messages, location: .UpperHistoryBlock) })
            let method = "payments.saveStarGift"
            transport.enqueue(method, [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5)), .error("SAVE_REJECTED")])
            var outcomes: [Bool] = []
            for id in ids {
                outcomes.append(try first(peer.acceptOnchainStarGift(messageId: id)))
            }
            XCTAssertEqual(outcomes, [true, false, true, true, false, false, false])
            XCTAssertFalse(try first(peer.acceptOnchainStarGift(messageId: MessageId(peerId: account.peerId, namespace: Namespaces.Message.Cloud, id: 11))))
            let broadcastId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(41))
            XCTAssertFalse(try first(peer.acceptOnchainStarGift(messageId: MessageId(peerId: broadcastId, namespace: Namespaces.Message.Cloud, id: 11))))

            let rewritten = try first(account.postbox.transaction { transaction in
                ids.prefix(original.count).map { transaction.getMessage($0)?.media.first as? TelegramMediaAction }
            })
            var expected = original
            expected[0] = media(saved: true, currency: ton)
            for index in expected.indices {
                let stored = try XCTUnwrap(rewritten[index])
                XCTAssertEqual(stored.action, expected[index].action, "message \(ids[index].id)")
            }
            let payloads: [Data] = [11, 12, 13, 14, 16].map { wireWords(0x2a2a697c, 0, 0x69279795, $0) }
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }
}
