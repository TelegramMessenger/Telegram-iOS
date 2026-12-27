import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func mutationBytes(_ bytes: Data) -> Data {
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func mutationText(_ text: String) -> Data {
    mutationBytes(Data(text.utf8))
}

private func mutationInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func mutationInputGift(_ id: Int64) -> Data {
    wireWords(0xf101aa7f) + mutationInputPeer(41) + wireLong(id)
}

private func mutationSlug(_ slug: String) -> Data {
    wireWords(0x2085c238) + mutationText(slug)
}

private func mutationAmount(_ value: Int64, nanos: UInt32 = 0, ton: Bool = false) -> Data {
    if ton {
        return wireWords(0x74aee3e0) + wireLong(value)
    }
    return wireWords(0xbbb6b4a3) + wireLong(value) + wireWords(nanos)
}

private func mutationCurrency(_ value: Int64, nanos: Int32 = 0, ton: Bool = false) -> CurrencyAmount {
    CurrencyAmount(amount: .init(value: value, nanos: nanos), currency: ton ? .ton : .stars)
}

private func mutationUniqueWire(id: Int64, slug: String, tone: UInt32 = 0, prices: [Data] = [], original: Bool = false) -> Data {
    let flags = tone | (prices.isEmpty ? 0 : 16)
    let backdrop = wireWords(0x9f2504e4) + mutationText("Ink") + wireWords(7, 8, 9, 10, 11, 0x36437737, 92)
    let from = wireWords(0x59511722) + wireLong(42)
    let to = wireWords(0x59511722) + wireLong(41)
    let details = wireWords(0xe0bff26c, 1) + from + to + wireWords(7150)
    let attributes = original ? [backdrop, details] : [backdrop]
    var data = wireWords(0xc6f3afb3, flags) + wireLong(id) + wireLong(21) + mutationText("Fixture") + mutationText(slug) + wireWords(17)
    data += wireVector(attributes) + wireWords(4, 100)
    if !prices.isEmpty {
        data += wireVector(prices)
    }
    return data
}

private func mutationSavedWire(_ gift: Data, id: Int64, date: UInt32 = 7200, flags: UInt32 = 0) -> Data {
    wireWords(0x41df43fc, flags | 0x800, date) + gift + wireLong(id)
}

private func mutationMessageGiftWire(_ gift: Data, message: UInt32) -> Data {
    wireWords(0x41df43fc, 0x4000a, 0x59511722) + wireLong(42) + wireWords(7200) + gift + wireWords(message) + wireLong(68)
}

private func mutationSavedPage(_ gifts: [Data], count: UInt32? = nil, notifications: Bool? = nil) -> Data {
    var data = wireWords(0x95f389b1, notifications == nil ? 0 : 2, count ?? UInt32(gifts.count))
    if let notifications {
        data += wireWords(notifications ? 0x997275b5 : 0xbc799737)
    }
    return data + wireVector(gifts) + wireVector([]) + wireVector([])
}

private func mutationSavedRequest(flags: UInt32 = 0) -> Data {
    wireWords(0xa319e569, flags) + mutationInputPeer(41) + mutationText("") + wireWords(36)
}

private func mutationUpdates() -> Data {
    wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private func mutationPaymentForm(id: Int64, price: Int64) -> Data {
    let invoice = wireWords(0x049ee584, 0) + mutationText("XTR")
    let labeledPrice = wireWords(0xcb296bf8) + mutationText("Fixture") + wireLong(price)
    return wireWords(0xb425cfe1) + wireLong(id) + invoice + wireVector([labeledPrice])
}

private func mutationUnique(_ gift: StarGift?) -> StarGift.UniqueGift? {
    if case let .unique(unique)? = gift {
        return unique
    }
    return nil
}

final class GiftMutationContracts: OfflineAccountCase {
    private func mutationFailure<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString = #filePath, line: UInt = #line) throws -> Failure {
        let ended = expectation(description: "Gift mutation failed")
        let result = Atomic<Failure?>(value: nil)
        let subscription = signal.start(next: { _ in
            XCTFail("Unexpected gift mutation value", file: file, line: line)
        }, error: { error in
            _ = result.swap(error)
            ended.fulfill()
        }, completed: {
            XCTFail("Expected gift mutation to fail", file: file, line: line)
            ended.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ended], timeout: 5)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    private var fixtureTokenKey: ItemCacheEntryId {
        let key = ValueBoxKey(length: 1)
        key.setUInt8(0, value: 1)
        return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key)
    }

    private func writeFixtureToken(_ account: Account, bytes: Data, expires: Int32 = .max) throws {
        let key = fixtureTokenKey
        let token = TemporaryTwoStepPasswordToken(token: bytes, validUntilDate: expires, requiresBiometrics: false)
        let entry = try XCTUnwrap(CodableEntry(token))
        _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: entry) })
    }

    private func cachedToken(_ account: Account) throws -> TemporaryTwoStepPasswordToken? {
        let key = fixtureTokenKey
        return try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(TemporaryTwoStepPasswordToken.self) })
    }

    func testWithdrawalAvailabilityProbesAnEmptyCredentialAndMapsServerChallenges() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let payments = TelegramEngine(account: account).payments
            let method = "payments.getStarGiftWithdrawalUrl"
            let id: Int64 = 9_007_199_254_740_993
            let reference = StarGiftReference.peer(peerId: PeerId(41), id: id)
            let missing = StarGiftReference.peer(peerId: PeerId(991), id: id)
            let cases: [(String, RequestStarGiftWithdrawalError)] = [
                ("PASSWORD_HASH_INVALID", .requestPassword),
                ("TMP_PASSWORD_REQUIRED", .requestPassword),
                ("PASSWORD_MISSING", .twoStepAuthMissing),
                ("PASSWORD_TOO_FRESH_481", .twoStepAuthTooFresh(481)),
                ("SESSION_TOO_FRESH_96", .authSessionTooFresh(96)),
                ("PASSWORD_TOO_FRESH_BAD", .generic),
                ("SESSION_TOO_FRESH_2147483648", .generic),
                ("UNKNOWN", .generic)
            ]
            let url = "https://fixture.invalid/gift-withdrawal"
            transport.enqueue(method, cases.map { .error($0.0) } + [.value(wireWords(0x84aa3a9c) + mutationText(url))])
            XCTAssertEqual(try mutationFailure(payments.checkStarGiftWithdrawalAvailability(reference: missing)), .generic)
            for (reason, expected) in cases {
                XCTAssertEqual(try mutationFailure(payments.checkStarGiftWithdrawalAvailability(reference: reference)), expected, reason)
            }
            XCTAssertTrue(try terminal(payments.checkStarGiftWithdrawalAvailability(reference: reference)))
            let packet = wireWords(0xc8ca817b, 0) + mutationInputGift(id) + wireWords(0)
            let expected: [Data] = Array(repeating: packet, count: cases.count + 1)
            XCTAssertEqual(transport.payloads(method), expected)
        }
    }

    func testCachedWithdrawalCredentialIsRetainedForRoutineErrorsAndClearedWhenRejected() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let method = "payments.getStarGiftWithdrawalUrl"
            let reference = StarGiftReference.slug(slug: "fixture-gift")
            let bytes = Data([0, 0xa9, 0xff, 7])
            let url = "https://fixture.invalid/gift/claim"
            let cases: [(ScriptedEngine.Reply, RequestStarGiftWithdrawalError)] = [
                (.rpcError(406, "FIXTURE_RESTRICTION"), .serverProvided(text: "FIXTURE_RESTRICTION")),
                (.error("FLOOD_WAIT_25"), .limitExceeded),
                (.error("PASSWORD_MISSING"), .twoStepAuthMissing),
                (.error("PASSWORD_TOO_FRESH_80"), .twoStepAuthTooFresh(80)),
                (.error("SESSION_TOO_FRESH_66"), .authSessionTooFresh(66)),
                (.error("PASSWORD_TOO_FRESH_BAD"), .generic),
                (.error("SESSION_TOO_FRESH_BAD"), .generic)
            ]
            transport.enqueue(method, [.value(wireWords(0x84aa3a9c) + mutationText(url))] + cases.map { $0.0 } + [.error("TMP_PASSWORD_INVALID")])

            XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)), .requestPassword)
            try writeFixtureToken(account, bytes: bytes, expires: 1)
            XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)), .requestPassword)
            XCTAssertEqual(try cachedToken(account)?.validUntilDate, 1)
            try writeFixtureToken(account, bytes: bytes)
            XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: "")), .invalidPassword)
            let value = try XCTUnwrap(try withdrawalURL(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)))
            XCTAssertEqual(value, url)

            for (_, expected) in cases {
                XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)), expected)
                XCTAssertEqual(try cachedToken(account)?.token, bytes)
            }
            XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)), .requestPassword)
            XCTAssertNil(try cachedToken(account))
            XCTAssertEqual(try mutationFailure(payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)), .requestPassword)
            let payloads: [Data] = Array(repeating: wireWords(0xc8ca817b, 0) + mutationSlug("fixture-gift") + mutationBytes(bytes), count: cases.count + 2)
            let passwordPayloads: [Data] = []
            XCTAssertEqual(transport.payloads(method), payloads)
            XCTAssertEqual(transport.payloads("account.getPassword"), passwordPayloads)
        }
    }

    private func withdrawalURL(_ signal: Signal<String, RequestStarGiftWithdrawalError>) throws -> String? {
        let arrived = expectation(description: "Withdrawal URL arrived")
        let value = Atomic<String?>(value: nil)
        let subscription = signal.start(next: { url in
            _ = value.swap(url)
            arrived.fulfill()
        }, error: { error in
            XCTFail("Unexpected withdrawal error: \(error)")
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return value.with { $0 }
    }

    func testProfileWithdrawalKeepsStateOnErrorAndSeparatesRemovalFromReload() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let firstReference = StarGiftReference.peer(peerId: peer, id: 301)
            let secondReference = StarGiftReference.peer(peerId: peer, id: 302)
            let method = "payments.withdrawStarGift"
            let list = "payments.getSavedStarGifts"
            let firstGift = mutationSavedWire(mutationUniqueWire(id: 91, slug: "remove"), id: 301)
            let secondGift = mutationSavedWire(mutationUniqueWire(id: 92, slug: "keep"), id: 302)
            let exported = mutationSavedWire(mutationUniqueWire(id: 92, slug: "kept-on-profile"), id: 302)
            transport.enqueue(list, [.value(mutationSavedPage([firstGift, secondGift])), .value(mutationSavedPage([exported]))])
            transport.enqueue(method, [.error("SESSION_TOO_FRESH_37"), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            let bytes = Data([0x41, 0x42, 0xa0])
            try writeFixtureToken(account, bytes: bytes)
            let context = ProfileGiftsContext(account: account, peerId: peer)
            let loaded = try first(context.state |> filter { $0.count == 2 })
            XCTAssertEqual(loaded.gifts.map(\.reference), [firstReference, secondReference])
            let failure = try mutationFailure(context.withdrawStarGift(reference: firstReference, keepOnProfile: false, password: nil))
            XCTAssertEqual(failure, .authSessionTooFresh(37))
            XCTAssertEqual(try first(context.state), loaded)
            XCTAssertTrue(try terminal(context.withdrawStarGift(reference: firstReference, keepOnProfile: false, password: nil)))
            let removed = try first(context.state |> filter { $0.count == 1 })
            XCTAssertEqual(removed.gifts.map(\.reference), [secondReference])
            XCTAssertEqual(removed.filteredGifts.map(\.reference), [secondReference])
            XCTAssertTrue(try terminal(context.withdrawStarGift(reference: secondReference, keepOnProfile: true, password: nil)))
            let updated = try first(context.state |> filter { mutationUnique($0.gifts.first?.gift)?.slug == "kept-on-profile" })
            XCTAssertEqual(updated.count, 1)
            XCTAssertEqual(updated.gifts.map(\.reference), [secondReference])
            let priceBytes = mutationBytes(bytes)
            let payloads: [Data] = [
                wireWords(0xec2030ae, 0) + mutationInputGift(301) + priceBytes,
                wireWords(0xec2030ae, 0) + mutationInputGift(301) + priceBytes,
                wireWords(0xec2030ae, 1) + mutationInputGift(302) + priceBytes
            ]
            let listPayloads: [Data] = [mutationSavedRequest(), mutationSavedRequest()]
            XCTAssertEqual(transport.payloads(method), payloads)
            XCTAssertEqual(transport.payloads(list), listPayloads)
        }
    }

    func testProfileDropOriginalDetailsChargesTheInvoiceAndRewritesStoredMessage() throws {
        try withAccount { account, transport in
            try seedUsers([41, 42], in: account)
            let peer = PeerId(41)
            let sender = PeerId(42)
            let message = MessageId(peerId: sender, namespace: Namespaces.Message.Cloud, id: 71)
            let reference = StarGiftReference.message(messageId: message)
            let gift = mutationUniqueWire(id: 91, slug: "original", original: true)
            transport.enqueue("payments.getSavedStarGifts", [.value(mutationSavedPage([mutationMessageGiftWire(gift, message: 71)]))])
            let context = ProfileGiftsContext(account: account, peerId: peer)
            let initial = try first(context.state |> filter { $0.count == 1 })
            let saved = try XCTUnwrap(initial.gifts.first)
            let unique = try XCTUnwrap(mutationUnique(saved.gift))
            XCTAssertEqual(saved.reference, reference)
            XCTAssertEqual(unique.attributes.map { $0.attributeType }, [.backdrop, .originalInfo])
            XCTAssertEqual(saved.dropOriginalDetailsStars, 68)

            func action(_ gift: StarGift.UniqueGift, dropPrice: Int64?) -> TelegramMediaAction {
                TelegramMediaAction(action: .starGiftUnique(gift: .unique(gift), isUpgrade: true, isTransferred: false, savedToProfile: true,
                    canExportDate: 7300, transferStars: 20, isRefunded: false, isPrepaidUpgrade: false, peerId: peer, senderId: sender, savedId: nil,
                    resaleAmount: nil, canTransferDate: 7400, canResaleDate: 7500, dropOriginalDetailsStars: dropPrice, assigned: false, fromOffer: false,
                    canCraftAt: 7600, isCrafted: false, text: "Keeps this note", entities: [.init(range: 0..<5, type: .Bold)], nameHidden: true))
            }

            let forward = StoreMessageForwardInfo(authorId: sender, sourceId: peer, sourceMessageId: nil, date: 7000, authorSignature: "Fixture Author", psaType: nil, flags: [])
            let stored = StoreMessage(id: message, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7200,
                flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: sender, text: "Stored text",
                attributes: [], media: [action(unique, dropPrice: 68)])
            _ = try first(account.postbox.transaction { $0.addMessages([stored], location: .UpperHistoryBlock) })

            let form = "payments.getPaymentForm"
            let send = "payments.sendStarsForm"
            transport.enqueue(form, [
                .value(mutationPaymentForm(id: 93, price: 68)),
                .error("FORM_UNAVAILABLE"),
                .value(mutationPaymentForm(id: 94, price: 68))
            ])
            transport.enqueue(send, [.value(wireWords(0x4e5f810d) + mutationUpdates()), .error("PAYMENT_UNAVAILABLE")])
            XCTAssertTrue(try terminal(context.dropOriginalDetails(reference: reference)))
            let changed = try first(context.state |> filter { mutationUnique($0.gifts.first?.gift)?.attributes.count == 1 })
            XCTAssertEqual(mutationUnique(changed.gifts.first?.gift)?.attributes.map { $0.attributeType }, [.backdrop])
            XCTAssertEqual(mutationUnique(changed.filteredGifts.first?.gift)?.attributes.map { $0.attributeType }, [.backdrop])
            let rewritten = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(message) }))
            XCTAssertEqual(rewritten.id, message)
            XCTAssertEqual(rewritten.text, "Stored text")
            XCTAssertEqual(rewritten.timestamp, 7200)
            XCTAssertEqual(rewritten.author?.id, sender)
            XCTAssertEqual(rewritten.forwardInfo?.authorSignature, "Fixture Author")
            XCTAssertEqual(rewritten.forwardInfo?.date, 7000)
            XCTAssertEqual(rewritten.media.count, 1)
            let rewrittenAction = try XCTUnwrap(rewritten.media.first as? TelegramMediaAction)
            let backdrop = try XCTUnwrap(unique.attributes.first)
            XCTAssertEqual(rewrittenAction.action, action(unique.withAttributes([backdrop]), dropPrice: nil).action)
            XCTAssertFalse(try terminal(context.dropOriginalDetails(reference: reference)))
            XCTAssertFalse(try terminal(context.dropOriginalDetails(reference: reference)))

            let invoice = wireWords(0x0923d8d1, 0x69279795, 71)
            let expectedForms: [Data] = Array(repeating: wireWords(0x37148dbb, 0) + invoice, count: 3)
            let expectedPayments: [Data] = [wireWords(0x7998c914) + wireLong(93) + invoice, wireWords(0x7998c914) + wireLong(94) + invoice]
            XCTAssertEqual(transport.payloads(form), expectedForms)
            XCTAssertEqual(transport.payloads(send), expectedPayments)
        }
    }

    func testConfirmedProfileMutationUpdatesBothContextsAndPrunesTonOnlyResults() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let ordinary = mutationSavedWire(mutationUniqueWire(id: 88, slug: "ordinary"), id: 308)
            let listed = mutationSavedWire(mutationUniqueWire(id: 91, slug: "listed", tone: 0xa0000, prices: [mutationAmount(42, ton: true)]), id: 301)
            let list = "payments.getSavedStarGifts"
            transport.enqueue(list, [.value(mutationSavedPage([listed, ordinary])), .value(mutationSavedPage([listed, ordinary])), .value(mutationSavedPage([listed]))])
            let main = ProfileGiftsContext(account: account, peerId: peer)
            _ = try first(main.state |> filter { $0.count == 2 })
            let second = ProfileGiftsContext(account: account, peerId: peer)
            _ = try first(second.state |> filter { $0.count == 2 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            let tonFilter: ProfileGiftsContext.Filters = [.unique, .displayed, .hidden, .onTonSale]
            main.updateFilter(tonFilter)
            let market = try first(main.state |> filter { $0.filter == tonFilter && $0.count == 1 })
            let initial = try XCTUnwrap(mutationUnique(market.filteredGifts.first?.gift))
            XCTAssertTrue(initial.isListedOnchain)
            XCTAssertEqual(initial.resellAmounts, [mutationCurrency(42, ton: true)])

            let local = initial.withResellAmounts([mutationCurrency(73, ton: true)])
            let staleRef = StarGiftReference.slug(slug: "older-reference")
            main.updateUniqueGiftLocally(reference: staleRef, gift: local)
            let changed = try first(main.state |> filter { mutationUnique($0.filteredGifts.first?.gift)?.resellAmounts == [mutationCurrency(73, ton: true)] })
            XCTAssertEqual(mutationUnique(changed.gifts.first?.gift)?.resellAmounts, [mutationCurrency(73, ton: true)])
            XCTAssertEqual(mutationUnique(try first(second.state).gifts.first?.gift)?.resellAmounts, [mutationCurrency(42, ton: true)])

            let priceRPC = "payments.updateStarGiftPrice"
            transport.enqueue(priceRPC, [.error("STARGIFT_RESELL_TOO_EARLY_51"), .value(mutationUpdates())])
            let amount = mutationCurrency(9_007_199_254_740_993, ton: true)
            let slug = StarGiftReference.slug(slug: "listed")
            guard case .starGiftResellTooEarly(51) = try mutationFailure(main.updateStarGiftResellPrice(reference: slug, price: amount, id: 91)) else {
                return XCTFail("Expected the resale cooldown")
            }
            XCTAssertEqual(try first(main.state), changed)
            XCTAssertTrue(try terminal(main.updateStarGiftResellPrice(reference: slug, price: amount, id: 91)))
            let repriced = try first(main.state |> filter { mutationUnique($0.filteredGifts.first?.gift)?.resellAmounts == [amount] })
            XCTAssertEqual(mutationUnique(repriced.gifts.first?.gift)?.resellAmounts, [amount])
            XCTAssertEqual(mutationUnique(repriced.gifts.first?.gift)?.resellForTonOnly, true)

            let delisted = initial.withResellAmounts(nil).withFlags([])
            second.updateUniqueGiftLocally(reference: staleRef, gift: delisted, confirmed: true)
            let pruned = try first(main.state |> filter { $0.count == 0 && $0.filteredGifts.isEmpty })
            XCTAssertEqual(pruned.gifts.map { mutationUnique($0.gift)?.slug }, ["listed", "ordinary"])
            XCTAssertEqual(mutationUnique(pruned.gifts.first?.gift)?.isListedOnchain, false)
            let propagated = try first(second.state |> filter { mutationUnique($0.gifts.first?.gift)?.isListedOnchain == false })
            XCTAssertEqual(propagated.count, 2)
            XCTAssertNil(mutationUnique(propagated.gifts.first?.gift)?.resellAmounts)
            let key = giftsEntryId(peerId: peer, collectionId: nil)
            let cache = try XCTUnwrap(first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(CachedProfileGifts.self) }))
            XCTAssertEqual(cache.count, 2)
            XCTAssertEqual(mutationUnique(cache.gifts.first?.gift)?.resellAmounts, [])
            let expectedPrice: [Data] = Array(repeating: wireWords(0xedbe6ccb) + mutationSlug("listed") + mutationAmount(9_007_199_254_740_993, ton: true), count: 2)
            let expectedLists: [Data] = [mutationSavedRequest(), mutationSavedRequest(), mutationSavedRequest(flags: 4484)]
            XCTAssertEqual(transport.payloads(priceRPC), expectedPrice)
            XCTAssertEqual(transport.payloads(list), expectedLists)
        }
    }

    func testMarketRepricesAndRemovesListingsOnlyWhenItsMutationCompletes() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let list = "payments.getResaleStarGifts"
            let form = "payments.getPaymentForm"
            let send = "payments.sendStarsForm"
            let price = "payments.updateStarGiftPrice"
            let edit = mutationUniqueWire(id: 91, slug: "edit", prices: [mutationAmount(65)])
            let buy = mutationUniqueWire(id: 92, slug: "buy", prices: [mutationAmount(82)])
            let page = wireWords(0x4f4956e5, 0, 2) + wireVector([edit, buy]) + wireVector([]) + wireVector([])
            transport.enqueue(list, [.value(page), .value(page)])
            transport.enqueue(form, [.value(mutationPaymentForm(id: 56, price: 83)), .value(mutationPaymentForm(id: 57, price: 82))])
            transport.enqueue(send, [.value(wireWords(0x4e5f810d) + mutationUpdates())])
            transport.enqueue(price, [.error("STARGIFT_RESELL_TOO_EARLY_15"), .value(mutationUpdates()), .value(mutationUpdates())])
            let context = ResaleGiftsContext(account: account, source: .collection(giftId: 21), forCrafting: false)
            let initial = try first(context.state |> filter { $0.count == 2 })
            XCTAssertEqual(initial.gifts.map { mutationUnique($0)?.slug }, ["edit", "buy"])

            let replacement = mutationCurrency(880, ton: true)
            guard case .starGiftResellTooEarly(15) = try mutationFailure(context.updateStarGiftResellPrice(slug: "edit", price: replacement)) else {
                return XCTFail("Expected a resale cooldown")
            }
            XCTAssertEqual(try first(context.state), initial)
            XCTAssertTrue(try terminal(context.updateStarGiftResellPrice(slug: "edit", price: replacement)))
            let repriced = try first(context.state |> filter { mutationUnique($0.gifts.first)?.resellAmounts == [replacement] })
            XCTAssertEqual(mutationUnique(repriced.gifts.first)?.resellForTonOnly, true)
            XCTAssertTrue(try terminal(context.updateStarGiftResellPrice(slug: "edit", price: nil)))
            let shortened = try first(context.state |> filter { $0.gifts.count == 1 })
            XCTAssertEqual(shortened.count, 2)
            XCTAssertEqual(shortened.gifts.map { mutationUnique($0)?.slug }, ["buy"])

            let peer = PeerId(41)
            guard case let .priceChanged(adjusted) = try mutationFailure(context.buyStarGift(slug: "buy", peerId: peer)) else {
                return XCTFail("Expected a price change for the loaded Stars listing")
            }
            XCTAssertEqual(adjusted, mutationCurrency(83))
            XCTAssertEqual(try first(context.state), shortened)
            XCTAssertTrue(try terminal(context.buyStarGift(slug: "buy", peerId: peer)))
            let purchased = try first(context.state |> filter { $0.count == 1 && $0.gifts.isEmpty })
            XCTAssertEqual(purchased.dataState, .ready(canLoadMore: false, nextOffset: nil))
            context.reload()
            let reloaded = try first(context.state |> filter { $0.count == 2 && $0.gifts.count == 1 })
            XCTAssertEqual(reloaded.gifts.map { mutationUnique($0)?.slug }, ["edit"])

            let invoice = wireWords(0xe9b0c658, 0) + mutationText("buy") + mutationInputPeer(41)
            let listRequest = wireWords(0x7a5fa236, 3) + wireLong(0) + wireLong(21) + mutationText("") + wireWords(36)
            let priceRequest = wireWords(0xedbe6ccb) + mutationSlug("edit")
            let markets: [Data] = [listRequest, listRequest]
            let forms: [Data] = Array(repeating: wireWords(0x37148dbb, 0) + invoice, count: 2)
            let sends: [Data] = [wireWords(0x7998c914) + wireLong(57) + invoice]
            let prices: [Data] = [priceRequest + mutationAmount(880, ton: true), priceRequest + mutationAmount(880, ton: true), priceRequest + mutationAmount(0)]
            XCTAssertEqual(transport.payloads(list), markets)
            XCTAssertEqual(transport.payloads(form), forms)
            XCTAssertEqual(transport.payloads(send), sends)
            XCTAssertEqual(transport.payloads(price), prices)
        }
    }

    func testBulkPinKeepsRequestedOrderAndHidingAPinRemovesItFromDisplayedResults() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let peer = PeerId(41)
            let refs: [StarGiftReference] = [301, 302, 303, 304].map { .peer(peerId: peer, id: $0) }
            let old = mutationSavedWire(mutationUniqueWire(id: 91, slug: "old-pin"), id: 301, date: 7200, flags: 4096)
            let hiddenGift = mutationUniqueWire(id: 92, slug: "new-pin")
            let hidden = mutationSavedWire(hiddenGift, id: 302, date: 7299, flags: 32)
            let pinned = mutationSavedWire(hiddenGift, id: 302, date: 7299, flags: 4096)
            let fresh = mutationSavedWire(mutationUniqueWire(id: 93, slug: "fresh"), id: 303, date: 7400)
            let ordinary = mutationSavedWire(mutationUniqueWire(id: 94, slug: "ordinary"), id: 304, date: 7390)
            let list = "payments.getSavedStarGifts"
            let pin = "payments.toggleStarGiftsPinnedToTop"
            let save = "payments.saveStarGift"
            transport.enqueue(list, [
                .value(mutationSavedPage([old, fresh, ordinary, hidden])),
                .value(mutationSavedPage([pinned, old, fresh, ordinary], notifications: true)),
                .value(mutationSavedPage([pinned, old, fresh, ordinary], notifications: false))
            ])
            transport.enqueue(pin, [.value(wireWords(0x997275b5))])
            transport.enqueue(save, [.value(wireWords(0x997275b5))])
            let hiddenSent = expectation(description: "Unsave request sent")
            transport.route(save) { _ in
                hiddenSent.fulfill()
                return .value(wireWords(0x997275b5))
            }

            let context = ProfileGiftsContext(account: account, peerId: peer)
            let original = try first(context.state |> filter { $0.count == 4 })
            XCTAssertEqual(original.gifts.map { $0.reference }, [refs[0], refs[2], refs[3], refs[1]])
            context.updatePinnedToTopStarGifts(references: [refs[1], .slug(slug: "unknown"), refs[0]])
            let reordered = try first(context.state |> filter { $0.gifts.first?.reference == refs[1] && $0.notificationsEnabled == true })
            XCTAssertEqual(reordered.gifts.map { $0.reference }, [refs[1], refs[0], refs[2], refs[3]])
            XCTAssertEqual(reordered.gifts.map { $0.pinnedToTop }, [true, true, false, false])
            XCTAssertEqual(reordered.gifts.map { $0.savedToProfile }, [true, true, true, true])

            let displayed: ProfileGiftsContext.Filters = [.unique, .displayed]
            context.updateFilter(displayed)
            let filtered = try first(context.state |> filter { $0.filter == displayed && $0.notificationsEnabled == false && $0.count == 4 && $0.dataState == .ready(canLoadMore: false, nextOffset: nil) })
            XCTAssertEqual(filtered.filteredGifts.map { $0.reference }, [refs[1], refs[0], refs[2], refs[3]])
            context.updateStarGiftAddedToProfile(reference: refs[1], added: false)
            let removed = try first(context.state |> filter { $0.filteredGifts.count == 3 })
            XCTAssertEqual(removed.gifts.map { $0.reference }, [refs[0], refs[2], refs[3], refs[1]])
            XCTAssertEqual(removed.gifts.map { $0.pinnedToTop }, [true, false, false, false])
            XCTAssertEqual(removed.gifts.map { $0.savedToProfile }, [true, true, true, false])
            XCTAssertEqual(removed.filteredGifts.map { $0.reference }, [refs[0], refs[2], refs[3]])
            wait(for: [hiddenSent], timeout: 5)
            let pinPayloads: [Data] = [wireWords(0x1513e7b0) + mutationInputPeer(41) + wireVector([mutationInputGift(302), mutationInputGift(301)])]
            let savePayloads: [Data] = [
                wireWords(0x2a2a697c, 0) + mutationInputGift(302),
                wireWords(0x2a2a697c, 1) + mutationInputGift(302)
            ]
            let listPayloads: [Data] = [mutationSavedRequest(), mutationSavedRequest(), mutationSavedRequest(flags: 389)]
            XCTAssertEqual(transport.payloads(pin), pinPayloads)
            XCTAssertEqual(transport.payloads(save), savePayloads)
            XCTAssertEqual(transport.payloads(list), listPayloads)
        }
    }
}
