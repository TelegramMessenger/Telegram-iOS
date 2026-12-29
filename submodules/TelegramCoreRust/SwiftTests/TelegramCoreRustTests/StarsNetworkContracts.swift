import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func starsWireString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func starsInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func starsPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func starsBalance(_ value: Int64, nanos: UInt32 = 0, ton: Bool = false) -> Data {
    let number = wireLong(value)
    return ton ? wireWords(0x74aee3e0) + number : wireWords(0xbbb6b4a3) + number + wireWords(nanos)
}

private func starsStatusWire(balance: Data = starsBalance(0), subscriptions: [Data]? = nil, subscriptionOffset: String? = nil, missingBalance: Int64? = nil, history: [Data]? = nil, next: String? = nil) -> Data {
    var flags: UInt32 = 0
    if next != nil { flags |= 1 }
    if subscriptions != nil { flags |= 2 }
    if subscriptionOffset != nil { flags |= 4 }
    if history != nil { flags |= 8 }
    if missingBalance != nil { flags |= 16 }
    var data = wireWords(0x6c9ce8ed, flags) + balance
    if let subscriptions { data += wireVector(subscriptions) }
    if let subscriptionOffset { data += starsWireString(subscriptionOffset) }
    if let missingBalance { data += wireLong(missingBalance) }
    if let history { data += wireVector(history) }
    if let next { data += starsWireString(next) }
    return data + wireVector([]) + wireVector([])
}

private func starsOptionWire(_ constructor: UInt32, _ flags: UInt32, count: Int64, product: String?, currency: String, amount: Int64) -> Data {
    var data = wireWords(constructor, flags) + wireLong(count)
    if let product { data += starsWireString(product) }
    return data + starsWireString(currency) + wireLong(amount)
}

private func starsTransactionWire(_ id: String, amount: Data, peer: Data, flags: UInt32 = 0) -> Data {
    wireWords(0x412c50f7, flags) + starsWireString(id) + amount + wireWords(7200) + peer
}

private func starsSubscriptionWire(_ id: String, peer: Int64, flags: UInt32, amount: Int64, invite: String? = nil, title: String? = nil, invoice: String? = nil) -> Data {
    var data = wireWords(0x2e6eab1a, flags) + starsWireString(id) + starsPeer(peer)
    data += wireWords(7500, 0x05416d58, 2_592_000) + wireLong(amount)
    if let invite { data += starsWireString(invite) }
    if let title { data += starsWireString(title) }
    if let invoice { data += starsWireString(invoice) }
    return data
}

private func starsPaymentReceipt(id: UInt32, peer: Int64, slug: String? = nil, reply: UInt32? = nil) -> Data {
    var data = wireWords(0x1f2b0afd, 0x7a800e0a, reply == nil ? 2 : 10, id) + starsPeer(peer)
    if let reply { data += wireWords(0xddb5ab75, 16, reply) }
    data += wireWords(7200, 0xc624b16e, slug == nil ? 0 : 1) + starsWireString("XTR") + wireLong(17)
    if let slug { data += starsWireString(slug) }
    return data + wireWords(0, 0)
}

private func starsPaymentResultWire(_ updates: [Data] = []) -> Data {
    wireWords(0x4e5f810d, 0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

final class StarsNetworkContracts: OfflineAccountCase {
    private typealias Transaction = StarsContext.State.Transaction

    func testTopUpOptionsPreserveOrderAndErrorReturnsEmpty() throws {
        try withAccount { account, engine in
            let method = "payments.getStarsTopupOptions"
            let options = [
                starsOptionWire(0x0bd915c0, 3, count: 9_007_199_254_740_993, product: "fixture.stars.12", currency: "USD", amount: Int64.max),
                starsOptionWire(0x0bd915c0, 0, count: 4, product: nil, currency: "EUR", amount: 0)
            ]
            engine.enqueue(method, [.value(wireVector(options)), .error("STARS_OPTIONS_UNAVAILABLE")])

            XCTAssertEqual(try first(_internal_starsTopUpOptions(account: account)), [
                StarsTopUpOption(count: 9_007_199_254_740_993, storeProductId: "fixture.stars.12", currency: "USD", amount: Int64.max, isExtended: true),
                StarsTopUpOption(count: 4, storeProductId: nil, currency: "EUR", amount: 0, isExtended: false)
            ])
            XCTAssertTrue(try first(_internal_starsTopUpOptions(account: account)).isEmpty)
            XCTAssertEqual(engine.payloads(method), [wireWords(0xc00ec7d3), wireWords(0xc00ec7d3)])
        }
    }

    func testGiftOptionsSendOnlyAResolvedInputUser() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getStarsGiftOptions"
            let option = starsOptionWire(0x5e0589f1, 2, count: 27, product: nil, currency: "XTR", amount: 45)
            engine.enqueue(method, [.value(wireVector([option])), .value(wireVector([])), .error("FIXTURE_REJECTED")])

            XCTAssertEqual(try first(_internal_starsGiftOptions(account: account, peerId: PeerId(41))), [
                StarsGiftOption(count: 27, storeProductId: nil, currency: "XTR", amount: 45, isExtended: true)
            ])
            XCTAssertTrue(try first(_internal_starsGiftOptions(account: account, peerId: PeerId(99))).isEmpty)
            XCTAssertTrue(try first(_internal_starsGiftOptions(account: account, peerId: nil)).isEmpty)
            XCTAssertEqual(engine.payloads(method), [
                wireWords(0xd3c96bc8, 1, 0xf21158c6) + wireLong(41) + wireLong(1041),
                wireWords(0xd3c96bc8, 0), wireWords(0xd3c96bc8, 0)
            ])
        }
    }

    func testGiveawayOptionsMapWinnersFlagsAndCanonicalStoreProduct() throws {
        try withAccount { account, engine in
            let method = "payments.getStarsGiveawayOptions"
            let winners = wireVector([
                wireWords(0x54236209, 1, 3) + wireLong(9_007_199_254_740_993),
                wireWords(0x54236209, 0, 5) + wireLong(11)
            ])
            let offer = wireWords(0x94ce852a, 7) + wireLong(700) + wireWords(13)
                + starsWireString("telegram_stars.topup.700") + starsWireString("EUR") + wireLong(999) + winners
            engine.enqueue(method, [.value(wireVector([offer])), .error("FIXTURE_REJECTED")])

            let options = try first(_internal_starsGiveawayOptions(account: account))
            XCTAssertEqual(options.count, 1)
            let option = try XCTUnwrap(options.first)
            XCTAssertEqual(option.count, 700)
            XCTAssertEqual(option.yearlyBoosts, 13)
            XCTAssertEqual(option.currency, "EUR")
            XCTAssertEqual(option.amount, 999)
            XCTAssertEqual(option.storeProductId, "org.telegram.telegramStars.topup.700")
            XCTAssertTrue(option.isExtended)
            XCTAssertTrue(option.isDefault)
            XCTAssertEqual(option.winners, [.init(users: 3, starsPerUser: 9_007_199_254_740_993, isDefault: true), .init(users: 5, starsPerUser: 11, isDefault: false)])
            XCTAssertTrue(try first(_internal_starsGiveawayOptions(account: account)).isEmpty)
            XCTAssertEqual(engine.payloads(method), [wireWords(0xbd1efd3e), wireWords(0xbd1efd3e)])
        }
    }

    func testStarsPaymentErrorsAreMappedAndMissingInvoiceDoesNotSend() throws {
        try withAccount { account, engine in
            let method = "payments.sendStarsForm"
            let missing = MessageId(peerId: PeerId(99), namespace: Namespaces.Message.Cloud, id: 77)
            let invalid = _internal_sendStarsPaymentForm(account: account, formId: 1, source: .message(missing))
            XCTAssertEqual(try paymentFailure(invalid), "generic")
            XCTAssertTrue(engine.payloads(method).isEmpty)

            let cases = [
                ("STARGIFT_ALREADY_UPGRADED", "serverProvided:STARGIFT_ALREADY_UPGRADED"),
                ("BOT_PRECHECKOUT_FAILED", "precheckoutFailed"), ("PAYMENT_FAILED", "paymentFailed"),
                ("INVOICE_ALREADY_PAID", "alreadyPaid"), ("MEDIA_ALREADY_PAID", "alreadyPaid"),
                ("STARGIFT_USAGE_LIMITED", "starGiftOutOfStock"), ("STARGIFT_USER_USAGE_LIMITED", "starGiftUserLimit"),
                ("FIXTURE_REJECTED", "generic")
            ]
            engine.enqueue(method, cases.map { .error($0.0) })
            for (description, expected) in cases {
                let signal = _internal_sendStarsPaymentForm(account: account, formId: 9_007_199_254_740_993, source: .slug("gift-order"))
                XCTAssertEqual(try paymentFailure(signal), expected, description)
            }
            engine.enqueue(method, [.rpcError(406, "FIXTURE_REJECTED")])
            let rejected = _internal_sendStarsPaymentForm(account: account, formId: 9_007_199_254_740_993, source: .slug("gift-order"))
            XCTAssertEqual(try paymentFailure(rejected), "serverProvided:FIXTURE_REJECTED")
            let payload = wireWords(0x7998c914) + wireLong(9_007_199_254_740_993) + wireWords(0xc326caef) + starsWireString("gift-order")
            XCTAssertEqual(engine.payloads(method), Array(repeating: payload, count: cases.count + 1))
        }
    }

    func testStarsPaymentReturnsVerificationAndMatchesOnlyTheCorrespondingReceipt() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.sendStarsForm"
            let verificationURL = "https://example.invalid/verify"
            engine.enqueue(method, [
                .value(wireWords(0xd8411139) + starsWireString(verificationURL)),
                .value(starsPaymentResultWire([starsPaymentReceipt(id: 70, peer: 41, slug: "other"), starsPaymentReceipt(id: 71, peer: 41, slug: "order")])),
                .value(starsPaymentResultWire([starsPaymentReceipt(id: 72, peer: 41, reply: 18), starsPaymentReceipt(id: 73, peer: 41, reply: 19)])),
                .value(starsPaymentResultWire())
            ])

            let verification = try paymentValue(_internal_sendStarsPaymentForm(account: account, formId: 11, source: .slug("order")))
            guard case let .externalVerificationRequired(url) = verification else { return XCTFail("Expected verification") }
            XCTAssertEqual(url, verificationURL)
            let slugReceipt = try paymentValue(_internal_sendStarsPaymentForm(account: account, formId: 12, source: .slug("order")))
            assertReceipt(slugReceipt, id: MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 71))
            let invoice = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 19)
            let messageReceipt = try paymentValue(_internal_sendStarsPaymentForm(account: account, formId: 13, source: .message(invoice)))
            assertReceipt(messageReceipt, id: MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 73))
            let emptyReceipt = try paymentValue(_internal_sendStarsPaymentForm(account: account, formId: 14, source: .starsChatSubscription(hash: "invite")))
            assertReceipt(emptyReceipt, id: nil)
            let expectedRequests: [Data] = [
                wireWords(0x7998c914) + wireLong(11) + wireWords(0xc326caef) + starsWireString("order"),
                wireWords(0x7998c914) + wireLong(12) + wireWords(0xc326caef) + starsWireString("order"),
                wireWords(0x7998c914) + wireLong(13) + wireWords(0xc5b56859) + starsInputPeer(41) + wireWords(19),
                wireWords(0x7998c914) + wireLong(14) + wireWords(0x34e793f1) + starsWireString("invite")
            ]
            XCTAssertEqual(engine.payloads(method), expectedRequests)
        }
    }

    func testTransactionLookupHandlesMissingPeerEmptyHistoryAndUnknownTransactionPeer() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getStarsTransactionsByID"
            XCTAssertNil(try lookup(account, peer: 99, id: "missing", ton: false, refund: false))
            XCTAssertTrue(engine.payloads(method).isEmpty)

            let missingPeer = starsTransactionWire("missing-peer", amount: starsBalance(1), peer: wireWords(0xd80da15d) + starsPeer(99))
            let appStore = starsTransactionWire("fallback", amount: starsBalance(2), peer: wireWords(0xb457b375))
            engine.enqueue(method, [
                .error("FIXTURE_REJECTED"), .value(starsStatusWire()), .value(starsStatusWire(history: [])),
                .value(starsStatusWire(history: [missingPeer, appStore]))
            ])
            for _ in 0..<4 {
                XCTAssertNil(try lookup(account, peer: 41, id: "lookup", ton: true, refund: true))
            }
            let expected = wireWords(0x2dca16b8, 1) + starsInputPeer(41) + wireVector([wireWords(0x206ae6d1, 1) + starsWireString("lookup")])
            XCTAssertEqual(engine.payloads(method), Array(repeating: expected, count: 4))
        }
    }

    func testTransactionLookupMapsKnownKindsAndUsesOnlyFirstHistoryEntry() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getStarsTransactionsByID"
            let kinds: [(UInt32, Transaction.Peer)] = [
                (0xb457b375, .appStore), (0x7b560a0b, .playMarket), (0xe92fd902, .fragment),
                (0x250dbaf8, .premiumBot), (0x60682812, .ads), (0xf9677aad, .apiLimitExtension), (0x95f2bfe4, .unsupported)
            ]
            let fallback = starsTransactionWire("fallback", amount: starsBalance(2), peer: wireWords(0xb457b375))
            engine.enqueue(method, kinds.map { kind in
                .value(starsStatusWire(history: [starsTransactionWire("lookup", amount: starsBalance(-9, nanos: 17), peer: wireWords(kind.0)), fallback]))
            })
            for (_, expected) in kinds {
                let transaction = try XCTUnwrap(lookup(account, peer: 41, id: "lookup", ton: false, refund: false))
                XCTAssertEqual(transaction.peer, expected)
                XCTAssertEqual(transaction.id, "lookup")
                XCTAssertEqual(transaction.count, CurrencyAmount(amount: StarsAmount(value: -9, nanos: 17), currency: .stars))
                XCTAssertEqual(transaction.flags.rawValue, 0)
                XCTAssertEqual(transaction.date, 7200)
                XCTAssertNil(transaction.paidMessageId)
                XCTAssertNil(transaction.giveawayMessageId)
            }
            let expected = wireWords(0x2dca16b8, 0) + starsInputPeer(41) + wireVector([wireWords(0x206ae6d1, 0) + starsWireString("lookup")])
            XCTAssertEqual(engine.payloads(method), Array(repeating: expected, count: kinds.count))
        }
    }

    func testTransactionLookupMapsRefundAndCommerceFieldsFromResolvedPeer() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42, 43], in: account)
            var rich = starsTransactionWire("rich", amount: starsBalance(-9_007_199_254_740_993, ton: true), peer: wireWords(0xd80da15d) + starsPeer(42), flags: 0x3fffbf7b)
            rich += starsWireString("Receipt") + starsWireString("Commerce fixture") + wireWords(7300) + starsWireString("https://example.invalid/receipt")
            rich += wireWords(73) + wireVector([]) + wireWords(2_592_000, 74, 5, 16)
            rich += starsPeer(43) + starsBalance(17, nanos: 18) + wireWords(19, 20, 7100, 7199)
            engine.enqueue("payments.getStarsTransactionsByID", [.value(starsStatusWire(history: [rich]))])

            let transaction = try XCTUnwrap(lookup(account, peer: 41, id: "rich", ton: true, refund: true))
            XCTAssertEqual(transaction.flags.rawValue, 65_533)
            XCTAssertEqual(transaction.count, CurrencyAmount(amount: StarsAmount(value: -9_007_199_254_740_993, nanos: 0), currency: .ton))
            guard case let .peer(peer) = transaction.peer else { return XCTFail("Expected resolved transaction peer") }
            XCTAssertEqual(peer.id, PeerId(42))
            XCTAssertEqual(transaction.title, "Receipt")
            XCTAssertEqual(transaction.description, "Commerce fixture")
            XCTAssertEqual(transaction.transactionDate, 7300)
            XCTAssertEqual(transaction.transactionUrl, "https://example.invalid/receipt")
            XCTAssertEqual(transaction.paidMessageId, MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 73))
            XCTAssertEqual(transaction.giveawayMessageId, MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: 74))
            XCTAssertTrue(transaction.media.isEmpty)
            XCTAssertEqual(transaction.subscriptionPeriod, 2_592_000)
            XCTAssertEqual(transaction.floodskipNumber, 5)
            XCTAssertEqual(transaction.starrefCommissionPermille, 16)
            XCTAssertEqual(transaction.starrefPeerId, PeerId(43))
            XCTAssertEqual(transaction.starrefAmount, StarsAmount(value: 17, nanos: 18))
            XCTAssertEqual(transaction.paidMessageCount, 19)
            XCTAssertEqual(transaction.premiumGiftMonths, 20)
            XCTAssertEqual(transaction.adsProceedsFromDate, 7100)
            XCTAssertEqual(transaction.adsProceedsToDate, 7199)
        }
    }

    func testSubscriptionMutationFlagsAndUnknownPeerNoOp() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let change = "payments.changeStarsSubscription"
            let fulfill = "payments.fulfillStarsSubscription"
            let missing = PeerId(99)
            XCTAssertTrue(try terminal(_internal_updateStarsSubscription(account: account, peerId: missing, subscriptionId: "sub", cancel: true)))
            XCTAssertTrue(try terminal(_internal_fulfillStarsSubscription(account: account, peerId: missing, subscriptionId: "sub")))
            XCTAssertTrue(engine.payloads(change).isEmpty)
            XCTAssertTrue(engine.payloads(fulfill).isEmpty)

            engine.enqueue(change, [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("FIXTURE_REJECTED")])
            engine.enqueue(fulfill, [.value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("FIXTURE_REJECTED")])
            XCTAssertTrue(try terminal(_internal_updateStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub", cancel: true)))
            XCTAssertTrue(try terminal(_internal_updateStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub", cancel: false)))
            XCTAssertFalse(try terminal(_internal_updateStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub", cancel: true)))
            XCTAssertTrue(try terminal(_internal_fulfillStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub")))
            XCTAssertTrue(try terminal(_internal_fulfillStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub")))
            XCTAssertFalse(try terminal(_internal_fulfillStarsSubscription(account: account, peerId: PeerId(41), subscriptionId: "sub")))

            let changePayload = wireWords(0xc7770878, 1) + starsInputPeer(41) + starsWireString("sub")
            XCTAssertEqual(engine.payloads(change), [changePayload + wireWords(0x997275b5), changePayload + wireWords(0xbc799737), changePayload + wireWords(0x997275b5)])
            let fulfillPayload = wireWords(0xcc5bebb3) + starsInputPeer(41) + starsWireString("sub")
            XCTAssertEqual(engine.payloads(fulfill), Array(repeating: fulfillPayload, count: 3))
        }
    }

    @MainActor
    func testTransactionPaginationUsesDirectionCurrencyAndServerOffsets() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getStarsTransactions"
            let one = starsTransactionWire("first", amount: starsBalance(8, ton: true), peer: wireWords(0xe92fd902))
            let two = starsTransactionWire("second", amount: starsBalance(9, ton: true), peer: wireWords(0xe92fd902))
            let three = starsTransactionWire("replacement", amount: starsBalance(11, ton: true), peer: wireWords(0xe92fd902))
            engine.enqueue(method, [
                .value(starsStatusWire(history: [one], next: "after")), .value(starsStatusWire(history: [two])),
                .value(starsStatusWire(history: [three])), .value(starsStatusWire(history: []))
            ])

            let history = StarsTransactionsContext(account: account, subject: .peer(peerId: PeerId(41), ton: true), mode: .incoming)
            history.loadMore()
            let firstPage = try first(history.state |> filter { !$0.isLoading && $0.transactions.map(\.id) == ["first"] })
            XCTAssertTrue(firstPage.canLoadMore)
            history.loadMore()
            let final = try first(history.state |> filter { !$0.isLoading && $0.transactions.map(\.id) == ["first", "second"] })
            XCTAssertFalse(final.canLoadMore)
            history.loadMore()
            history.reload()
            let replaced = try first(history.state |> filter { !$0.isLoading && $0.transactions.map(\.id) == ["replacement"] })
            XCTAssertFalse(replaced.canLoadMore)

            let outgoing = StarsTransactionsContext(account: account, subject: .peer(peerId: PeerId(41), ton: false), mode: .outgoing)
            outgoing.loadMore()
            let noOutgoing = try first(outgoing.state |> filter { !$0.isLoading && !$0.canLoadMore })
            XCTAssertTrue(noOutgoing.transactions.isEmpty)
            let incomingRequest = wireWords(0x69da4557, 17) + starsInputPeer(41)
            let expectedRequests: [Data] = [
                incomingRequest + starsWireString("") + wireWords(25), incomingRequest + starsWireString("after") + wireWords(50),
                incomingRequest + starsWireString("") + wireWords(25),
                wireWords(0x69da4557, 2) + starsInputPeer(41) + starsWireString("") + wireWords(25)
            ]
            XCTAssertEqual(engine.payloads(method), expectedRequests)
        }
    }

    @MainActor
    func testSubscriptionsFilterMissingBalanceAppendPagesAndRecoverFromFrozenMethod() throws {
        try withAccount { account, engine in
            try seedUsers([1000, 41], in: account)
            let method = "payments.getStarsSubscriptions"
            let due = starsSubscriptionWire("past-due", peer: 41, flags: 223, amount: 9_007_199_254_740_993, invite: "invite", title: "Fixture subscription", invoice: "invoice")
            let paid = starsSubscriptionWire("paid", peer: 41, flags: 0, amount: 3)
            let unknown = starsSubscriptionWire("unknown", peer: 99, flags: 4, amount: 5)
            let second = starsSubscriptionWire("second", peer: 41, flags: 4, amount: 6)
            engine.enqueue(method, [
                .value(starsStatusWire(balance: starsBalance(990), subscriptions: [paid, unknown, due], subscriptionOffset: "next", missingBalance: 9)),
                .value(starsStatusWire(subscriptions: [second])), .error("FROZEN_METHOD_INVALID")
            ])

            let context = StarsSubscriptionsContext(account: account, starsContext: nil, missingBalance: true)
            let page = try first(context.state |> filter { !$0.isLoading && $0.subscriptions.map(\.id) == ["past-due"] })
            XCTAssertEqual(page.balance, StarsAmount(value: 9, nanos: 0))
            XCTAssertTrue(page.canLoadMore)
            let subscription = try XCTUnwrap(page.subscriptions.first)
            XCTAssertEqual(subscription.flags, [.isCancelled, .canRefulfill, .missingBalance, .isCancelledByBot])
            XCTAssertEqual(subscription.peer.id, PeerId(41))
            XCTAssertEqual(subscription.untilDate, 7500)
            XCTAssertEqual(subscription.pricing.period, 2_592_000)
            XCTAssertEqual(subscription.pricing.amount, StarsAmount(value: 9_007_199_254_740_993, nanos: 0))
            XCTAssertEqual(subscription.inviteHash, "invite")
            XCTAssertEqual(subscription.title, "Fixture subscription")
            XCTAssertEqual(subscription.invoiceSlug, "invoice")

            context.loadMore()
            let final = try first(context.state |> filter { !$0.isLoading && $0.subscriptions.map(\.id) == ["past-due", "second"] })
            XCTAssertEqual(final.balance, .zero)
            XCTAssertFalse(final.canLoadMore)
            let frozenContext = StarsSubscriptionsContext(account: account, starsContext: nil, missingBalance: false)
            let frozen = try first(frozenContext.state |> filter { !$0.isLoading && !$0.canLoadMore })
            XCTAssertEqual(frozen.balance, .zero)
            XCTAssertTrue(frozen.subscriptions.isEmpty)
            XCTAssertEqual(engine.payloads(method), [
                wireWords(0x032512c5, 1, 0x7da07ec9) + starsWireString(""),
                wireWords(0x032512c5, 1, 0x7da07ec9) + starsWireString("next"),
                wireWords(0x032512c5, 0, 0x7da07ec9) + starsWireString("")
            ])
        }
    }

    @MainActor
    func testBalanceStatusUsesCurrencyFlagAndReplacesOptimisticTransactions() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let method = "payments.getStarsStatus"
            let serverTransaction = starsTransactionWire("server", amount: starsBalance(5, nanos: 900_000_000), peer: wireWords(0xb457b375))
            let refreshedTransaction = starsTransactionWire("refreshed", amount: starsBalance(7, nanos: 1), peer: wireWords(0xb457b375))
            engine.enqueue(method, [
                .value(starsStatusWire(balance: starsBalance(5, nanos: 900_000_000), history: [serverTransaction], next: "more")),
                .value(starsStatusWire(balance: starsBalance(7, nanos: 1), history: [refreshedTransaction])),
                .value(starsStatusWire(balance: starsBalance(99, ton: true)))
            ])

            let context = StarsContext(account: account, ton: false)
            let loaded = try XCTUnwrap(first(context.state |> filter { $0?.transactions.first?.id == "server" }))
            XCTAssertEqual(loaded.balance, StarsAmount(value: 5, nanos: 900_000_000))
            XCTAssertTrue(loaded.canLoadMoreTransactions)

            context.add(balance: StarsAmount(value: 0, nanos: 200_000_000))
            let optimistic = try XCTUnwrap(first(context.state |> filter { $0?.transactions.count == 2 }))
            XCTAssertEqual(optimistic.balance, StarsAmount(value: 6, nanos: 100_000_000))
            XCTAssertTrue(optimistic.flags.contains(.isPendingBalance))
            let local = try XCTUnwrap(optimistic.transactions.first)
            XCTAssertEqual(local.flags, .isLocal)
            XCTAssertEqual(local.count, CurrencyAmount(amount: StarsAmount(value: 0, nanos: 200_000_000), currency: .stars))
            XCTAssertEqual(local.peer, .appStore)
            XCTAssertEqual(optimistic.transactions.last?.id, "server")

            context.add(balance: StarsAmount(value: -7, nanos: 0), addTransaction: false)
            let clamped = try XCTUnwrap(first(context.state |> filter { $0?.balance == .zero }))
            XCTAssertEqual(clamped.transactions.map(\.id), optimistic.transactions.map(\.id))
            context.load(force: false)
            context.load(force: true)
            let refreshed = try XCTUnwrap(first(context.state |> filter { $0?.transactions.first?.id == "refreshed" }))
            XCTAssertEqual(refreshed.balance, StarsAmount(value: 7, nanos: 1))
            XCTAssertFalse(refreshed.flags.contains(.isPendingBalance))
            XCTAssertFalse(refreshed.canLoadMoreTransactions)
            XCTAssertEqual(refreshed.transactions.map(\.id), ["refreshed"])

            let tonContext = StarsContext(account: account, ton: true)
            let ton = try XCTUnwrap(first(tonContext.state |> filter { $0?.balance.value == 99 }))
            XCTAssertEqual(ton.balance, StarsAmount(value: 99, nanos: 0))
            XCTAssertTrue(ton.transactions.isEmpty)
            XCTAssertEqual(engine.payloads(method), [
                wireWords(0x4ea9b3bf, 0) + starsInputPeer(1000), wireWords(0x4ea9b3bf, 0) + starsInputPeer(1000),
                wireWords(0x4ea9b3bf, 1) + starsInputPeer(1000)
            ])
        }
    }

    private func lookup(_ account: Account, peer: Int64, id: String, ton: Bool, refund: Bool) throws -> Transaction? {
        let reference = StarsTransactionReference(peerId: PeerId(peer), ton: ton, id: id, isRefund: refund)
        return try first(_internal_getStarsTransaction(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, transactionReference: reference))
    }

    private enum PaymentOutcome {
        case value(SendBotPaymentResult)
        case failure(SendBotPaymentFormError)
    }

    private func paymentOutcome(_ signal: Signal<SendBotPaymentResult, SendBotPaymentFormError>) throws -> PaymentOutcome {
        let arrived = expectation(description: "Stars payment returned")
        let response = Atomic<PaymentOutcome?>(value: nil)
        let subscription = signal.start(next: { value in
            _ = response.swap(.value(value))
            arrived.fulfill()
        }, error: { error in
            _ = response.swap(.failure(error))
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return try XCTUnwrap(response.with { $0 })
    }

    private func paymentValue(_ signal: Signal<SendBotPaymentResult, SendBotPaymentFormError>) throws -> SendBotPaymentResult {
        let result = try paymentOutcome(signal)
        if case let .value(value) = result { return value }
        XCTFail("Expected success, got \(result)")
        throw NSError(domain: "StarsNetworkContracts", code: 1)
    }

    private func paymentFailure(_ signal: Signal<SendBotPaymentResult, SendBotPaymentFormError>) throws -> String {
        let result = try paymentOutcome(signal)
        guard case let .failure(error) = result else {
            XCTFail("Expected payment error")
            return "unexpectedSuccess"
        }
        if case let .serverProvided(message) = error { return "serverProvided:" + message }
        return String(describing: error)
    }

    private func assertReceipt(_ value: SendBotPaymentResult, id: MessageId?, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .done(receiptId, subscription, gift) = value else {
            return XCTFail("Expected completed payment", file: file, line: line)
        }
        XCTAssertEqual(receiptId, id, file: file, line: line)
        XCTAssertNil(subscription, file: file, line: line)
        XCTAssertNil(gift, file: file, line: line)
    }
}
