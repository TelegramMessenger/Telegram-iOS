import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func edgeStarsText(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func edgeStarsInputPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func edgeStarsPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func edgeStarsAmount(_ value: Int64, nanos: UInt32 = 0, ton: Bool = false) -> Data {
    if ton {
        return wireWords(0x74aee3e0) + wireLong(value)
    }
    return wireWords(0xbbb6b4a3) + wireLong(value) + wireWords(nanos)
}

private func edgeStarsTransaction(_ id: String, amount: Data, date: UInt32 = 7200, peer: Data = wireWords(0xb457b375), flags: UInt32 = 0) -> Data {
    wireWords(0x412c50f7, flags) + edgeStarsText(id) + amount + wireWords(date) + peer
}

private func edgeStarsStatus(balance: Data = edgeStarsAmount(0), history: [Data]? = nil, next: String? = nil, subscriptions: [Data]? = nil, missing: Int64? = nil, users: [Data] = []) -> Data {
    let historyBit: UInt32 = history == nil ? 0 : 8
    let nextBit: UInt32 = next == nil ? 0 : 1
    let subscriptionsBit: UInt32 = subscriptions == nil ? 0 : 2
    let missingBit: UInt32 = missing == nil ? 0 : 16
    var data = wireWords(0x6c9ce8ed, historyBit | nextBit | subscriptionsBit | missingBit) + balance
    if let subscriptions { data += wireVector(subscriptions) }
    if let missing { data += wireLong(missing) }
    if let history { data += wireVector(history) }
    if let next { data += edgeStarsText(next) }
    return data + wireVector([]) + wireVector(users)
}

private func edgeStarsPhoto(_ url: String, size: UInt32) -> Data {
    wireWords(0xf9c8bcc6) + edgeStarsText(url) + wireWords(size) + edgeStarsText("image/png") + wireVector([])
}

private func edgeStarsTransactionsRequest(_ id: Int64, flags: UInt32, offset: String = "", limit: UInt32 = 25) -> Data {
    wireWords(0x69da4557, flags) + edgeStarsInputPeer(id) + edgeStarsText(offset) + wireWords(limit)
}

final class StarsEdgesContracts: OfflineAccountCase {
    @MainActor
    func testWalletProjectionsReplaceOptimismAndOnlyFirstAllPageReplacesWalletHistory() throws {
        try withAccount { account, transport in
            try seedUsers([1000], in: account)
            let payments = TelegramEngine(account: account).payments
            let status = "payments.getStarsStatus"
            let history = "payments.getStarsTransactions"
            let oldPositive = edgeStarsTransaction("old-positive", amount: edgeStarsAmount(3, ton: true))
            let oldNegative = edgeStarsTransaction("old-negative", amount: edgeStarsAmount(-5, ton: true))
            let zero = edgeStarsTransaction("zero", amount: edgeStarsAmount(0, ton: true))
            let newPositive = edgeStarsTransaction("new-positive", amount: edgeStarsAmount(17, ton: true))
            let older = edgeStarsTransaction("older", amount: edgeStarsAmount(-31, ton: true))
            let incomingOnly = edgeStarsTransaction("incoming-page", amount: edgeStarsAmount(37, ton: true))
            transport.enqueue(status, [.value(edgeStarsStatus(balance: edgeStarsAmount(101, ton: true), history: [oldPositive, oldNegative, zero], next: "wallet-cursor"))])
            transport.enqueue(history, [
                .value(edgeStarsStatus(balance: edgeStarsAmount(201, ton: true), history: [newPositive, oldPositive], next: "ledger-page")),
                .value(edgeStarsStatus(balance: edgeStarsAmount(203, ton: true), history: [older])),
                .value(edgeStarsStatus(balance: edgeStarsAmount(205, ton: true), history: [incomingOnly, newPositive, oldPositive]))
            ])

            let wallet = payments.peerTonContext()
            let before = try XCTUnwrap(first(wallet.state |> filter { $0?.balance.value == 101 }))
            XCTAssertEqual(before.transactions.map(\.id), ["old-positive", "old-negative", "zero"])
            let all = payments.peerStarsTransactionsContext(subject: .starsContext(wallet), mode: .all)
            let incoming = payments.peerStarsTransactionsContext(subject: .starsContext(wallet), mode: .incoming)
            let outgoing = payments.peerStarsTransactionsContext(subject: .starsContext(wallet), mode: .outgoing)
            XCTAssertEqual(try first(all.state).transactions.map(\.id), ["old-positive", "old-negative", "zero"])
            XCTAssertEqual(try first(incoming.state).transactions.map(\.id), ["old-positive"])
            XCTAssertEqual(try first(outgoing.state).transactions.map(\.id), ["old-negative"])

            wallet.add(balance: .init(value: 8, nanos: 0))
            let pendingWallet = try XCTUnwrap(first(wallet.state |> filter { $0?.flags.contains(.isPendingBalance) == true }))
            XCTAssertEqual(pendingWallet.balance, .init(value: 109, nanos: 0))
            let local = try XCTUnwrap(pendingWallet.transactions.first)
            XCTAssertEqual(local.flags, .isLocal)
            XCTAssertEqual(local.count, .init(amount: .init(value: 8, nanos: 0), currency: .ton))
            XCTAssertEqual(local.peer, .appStore)
            let pending = try first(incoming.state |> filter { $0.transactions.first?.flags.contains(.isLocal) == true })
            XCTAssertEqual(pending.transactions.map(\.id), [local.id, "old-positive"])
            XCTAssertEqual(try first(outgoing.state).transactions.map(\.id), ["old-negative"])

            let updated = expectation(description: "Pending wallet reconciled")
            let notification = (wallet.onUpdate |> take(1)).start(next: { updated.fulfill() })
            defer { notification.dispose() }
            all.loadMore()
            let settled = try XCTUnwrap(first(wallet.state |> filter { $0?.balance.value == 201 }))
            wait(for: [updated], timeout: 5)
            XCTAssertEqual(settled.flags, [])
            XCTAssertEqual(settled.transactions.map(\.id), ["new-positive", "old-positive"])
            let incomingReconciled = try first(incoming.state |> filter { $0.transactions.first?.id == "new-positive" })
            XCTAssertEqual(incomingReconciled.transactions.map(\.id), ["new-positive", "old-positive"])
            XCTAssertEqual(try first(outgoing.state).transactions.map(\.id), ["old-negative"])

            all.loadMore()
            let second = try first(all.state |> filter { !$0.isLoading && !$0.canLoadMore })
            XCTAssertEqual(second.transactions.map(\.id), ["new-positive", "old-positive", "older"])
            let balanceOnly = try XCTUnwrap(first(wallet.state |> filter { $0?.balance.value == 203 }))
            XCTAssertEqual(balanceOnly.transactions.map(\.id), ["new-positive", "old-positive"])

            incoming.loadMore()
            let incomingPage = try first(incoming.state |> filter { !$0.isLoading && !$0.canLoadMore })
            XCTAssertEqual(incomingPage.transactions.map(\.id), ["incoming-page", "new-positive", "old-positive"])
            let filteredBalance = try XCTUnwrap(first(wallet.state |> filter { $0?.balance.value == 205 }))
            XCTAssertEqual(filteredBalance.transactions.map(\.id), ["new-positive", "old-positive"])
            let statusPayloads: [Data] = [wireWords(0x4ea9b3bf, 1) + edgeStarsInputPeer(1000)]
            let historyPayloads: [Data] = [
                edgeStarsTransactionsRequest(1000, flags: 16),
                edgeStarsTransactionsRequest(1000, flags: 16, offset: "ledger-page", limit: 50),
                edgeStarsTransactionsRequest(1000, flags: 17)
            ]
            XCTAssertEqual(transport.payloads(status), statusPayloads)
            XCTAssertEqual(transport.payloads(history), historyPayloads)
        }
    }

    @MainActor
    func testDerivedTransactionViewsSeedFromParentWithoutOverwritingTheirPopulatedPages() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let payments = TelegramEngine(account: account).payments
            let method = "payments.getStarsTransactions"
            let positive = edgeStarsTransaction("credit", amount: edgeStarsAmount(0, nanos: 2))
            let negative = edgeStarsTransaction("debit", amount: edgeStarsAmount(-1, nanos: 999_999_999))
            let zero = edgeStarsTransaction("zero", amount: edgeStarsAmount(0))
            let replacement = edgeStarsTransaction("replacement", amount: edgeStarsAmount(-51))
            transport.enqueue(method, [.error("RETRY_ONCE"), .value(edgeStarsStatus(history: [positive, zero, negative])), .value(edgeStarsStatus(history: [replacement]))])

            let parent = payments.peerStarsTransactionsContext(subject: .peer(peerId: PeerId(41), ton: false), mode: .all)
            let all = payments.peerStarsTransactionsContext(subject: .starsTransactionsContext(parent), mode: .all)
            let incoming = payments.peerStarsTransactionsContext(subject: .starsTransactionsContext(parent), mode: .incoming)
            let outgoing = payments.peerStarsTransactionsContext(subject: .starsTransactionsContext(parent), mode: .outgoing)
            XCTAssertEqual(try first(all.state).transactions, [])
            XCTAssertEqual(try first(incoming.state).transactions, [])
            XCTAssertEqual(try first(outgoing.state).transactions, [])

            parent.loadMore()
            let populated = try first(all.state |> filter { $0.transactions.count == 3 })
            XCTAssertEqual(populated.transactions.map(\.id), ["credit", "zero", "debit"])
            let inbound = try first(incoming.state |> filter { !$0.transactions.isEmpty })
            XCTAssertEqual(inbound.transactions.map(\.id), ["credit"])
            let outbound = try first(outgoing.state |> filter { !$0.transactions.isEmpty })
            XCTAssertEqual(outbound.transactions.map(\.id), ["debit"])
            XCTAssertEqual(outbound.transactions.first?.count.amount, .init(value: -1, nanos: 999_999_999))
            XCTAssertEqual(inbound.transactions.first?.count.amount, .init(value: 0, nanos: 2))

            parent.reload()
            let updatedParent = try first(parent.state |> filter { $0.transactions.first?.id == "replacement" })
            XCTAssertFalse(updatedParent.isLoading)
            XCTAssertFalse(updatedParent.canLoadMore)
            XCTAssertEqual(try first(all.state).transactions.map(\.id), ["credit", "zero", "debit"])
            XCTAssertEqual(try first(incoming.state).transactions.map(\.id), ["credit"])
            XCTAssertEqual(try first(outgoing.state).transactions.map(\.id), ["debit"])
            let late = payments.peerStarsTransactionsContext(subject: .starsTransactionsContext(parent), mode: .outgoing)
            XCTAssertEqual(try first(late.state).transactions.map(\.id), ["replacement"])
            let lateIncoming = payments.peerStarsTransactionsContext(subject: .starsTransactionsContext(parent), mode: .incoming)
            XCTAssertTrue(try first(lateIncoming.state).transactions.isEmpty)
            let payloads: [Data] = Array(repeating: edgeStarsTransactionsRequest(41, flags: 0), count: 3)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    @MainActor
    func testSubscriptionContextMutationsAndRefreshPreserveFieldsAndMissingBalance() throws {
        try withAccount { account, transport in
            try seedUsers([1000, 41], in: account)
            let payments = TelegramEngine(account: account).payments
            let list = "payments.getStarsSubscriptions"
            let change = "payments.changeStarsSubscription"
            let url = "https://fixture.invalid/subscription.png"
            func subscription(_ id: String, price: Int64) -> Data {
                let prefix = wireWords(0x2e6eab1a, 0x7e) + edgeStarsText(id) + edgeStarsPeer(41)
                let pricing = wireWords(7500, 0x05416d58, 300) + wireLong(price)
                let details = edgeStarsText("invite") + edgeStarsText("Subscription")
                return prefix + pricing + details + edgeStarsPhoto(url, size: 272) + edgeStarsText("invoice")
            }
            let changes = (0..<3).map { expectation(description: "Subscription change \($0)") }
            let calls = Atomic<Int>(value: 0)
            transport.route(change) { _ in
                let index = calls.with { $0 }
                _ = calls.modify { $0 + 1 }
                if changes.indices.contains(index) {
                    changes[index].fulfill()
                }
                return index == 1 ? .error("UPDATE_REJECTED") : .value(wireWords(0x997275b5))
            }
            transport.enqueue(list, [
                .value(edgeStarsStatus(balance: edgeStarsAmount(100), subscriptions: [subscription("old", price: 45)], missing: 19)),
                .value(edgeStarsStatus(balance: edgeStarsAmount(200), subscriptions: [subscription("refreshed", price: 48)], missing: 23)),
                .value(edgeStarsStatus(balance: edgeStarsAmount(300), subscriptions: [subscription("forced", price: 77)], missing: 31))
            ])
            let context = payments.peerStarsSubscriptionsContext(starsContext: nil, missingBalance: false)
            let loaded = try first(context.state |> filter { $0.subscriptions.first?.id == "old" })
            XCTAssertEqual(loaded.balance, .init(value: 19, nanos: 0))
            let old = try XCTUnwrap(loaded.subscriptions.first)
            XCTAssertEqual(old.flags, [.canRefulfill, .missingBalance])
            XCTAssertEqual((old.photo?.resource as? HttpReferenceMediaResource)?.url, url)
            XCTAssertEqual(old.photo?.size, 272)
            XCTAssertEqual(old.invoiceSlug, "invoice")

            context.updateSubscription(id: "old", cancel: true)
            wait(for: [changes[0]], timeout: 5)
            let cancelled = try first(context.state |> filter { $0.subscriptions.first?.flags.contains(.isCancelled) == true })
            let modified = try XCTUnwrap(cancelled.subscriptions.first)
            XCTAssertEqual(modified.flags, [.canRefulfill, .missingBalance, .isCancelled])
            XCTAssertEqual(modified.peer, old.peer)
            XCTAssertEqual(modified.photo, old.photo)
            XCTAssertEqual(modified.pricing, old.pricing)
            XCTAssertEqual(modified.inviteHash, "invite")
            XCTAssertEqual(modified.title, "Subscription")

            context.updateSubscription(id: "old", cancel: false)
            wait(for: [changes[1]], timeout: 5)
            let uncancelled = try first(context.state |> filter { $0.subscriptions.first?.flags.contains(.isCancelled) == false })
            XCTAssertEqual(uncancelled.subscriptions, [old])
            context.updateSubscription(id: "unknown", cancel: true)
            wait(for: [changes[2]], timeout: 5)
            XCTAssertEqual(try first(context.state), uncancelled)

            context.load(force: false)
            let refreshed = try first(context.state |> filter { $0.subscriptions.first?.id == "refreshed" })
            XCTAssertEqual(refreshed.balance, .init(value: 19, nanos: 0))
            XCTAssertEqual(refreshed.subscriptions.first?.pricing.amount.value, 48)
            context.load(force: false)
            context.load(force: true)
            let forced = try first(context.state |> filter { $0.subscriptions.first?.id == "forced" })
            XCTAssertEqual(forced.balance, .init(value: 19, nanos: 0))
            XCTAssertEqual(forced.subscriptions.first?.pricing.amount.value, 77)
            XCTAssertFalse(forced.canLoadMore)
            let listPayloads: [Data] = Array(repeating: wireWords(0x032512c5, 0, 0x7da07ec9) + edgeStarsText(""), count: 3)
            let changeRequest = wireWords(0xc7770878, 1) + edgeStarsInputPeer(1000)
            let changePayloads: [Data] = [
                changeRequest + edgeStarsText("old") + wireWords(0x997275b5),
                changeRequest + edgeStarsText("old") + wireWords(0xbc799737),
                changeRequest + edgeStarsText("unknown") + wireWords(0x997275b5)
            ]
            XCTAssertEqual(transport.payloads(list), listPayloads)
            XCTAssertEqual(transport.payloads(change), changePayloads)
        }
    }

    @MainActor
    func testWalletHistoryResolvesResponsePeersAndMapsPhotoMediaAndGift() throws {
        try withAccount { account, transport in
            try seedUsers([1000], in: account)
            let method = "payments.getStarsStatus"
            let photoURL = "https://fixture.invalid/ledger.png"
            let contact = wireWords(0x70322949) + edgeStarsText("+15550100042") + edgeStarsText("Contact")
                + edgeStarsText("Fixture") + edgeStarsText("") + wireLong(42)
            let gift = wireWords(0xc6f3afb3, 0) + wireLong(91) + wireLong(21) + edgeStarsText("Ledger Gift") + edgeStarsText("ledger-gift") + wireWords(11)
                + wireVector([]) + wireWords(3, 10)
            let richPeer = wireWords(0xd80da15d) + edgeStarsPeer(42)
            var rich = edgeStarsTransaction("rich-media", amount: edgeStarsAmount(-5, nanos: 21), date: 7211, peer: richPeer, flags: 0x4304)
            rich += edgeStarsPhoto(photoURL, size: 174) + wireWords(78)
            rich += wireVector([wireWords(0xee479c64, 0x3ded6320), wireWords(0xee479c64) + contact]) + gift
            let omitted = edgeStarsTransaction("unresolved", amount: edgeStarsAmount(1), peer: wireWords(0xd80da15d) + edgeStarsPeer(99))
            let user = wireWords(0xb1b8cc83, 3, 0) + wireLong(42) + wireLong(1042) + edgeStarsText("Receipt Owner")
            transport.enqueue(method, [.value(edgeStarsStatus(balance: edgeStarsAmount(117, nanos: 99), history: [omitted, rich], users: [user]))])
            let wallet = TelegramEngine(account: account).payments.peerStarsContext()
            let status = try XCTUnwrap(first(wallet.state |> filter { $0?.balance.value == 117 }))
            XCTAssertEqual(status.balance, .init(value: 117, nanos: 99))
            XCTAssertEqual(status.transactions.map { $0.id }, ["rich-media"])
            let item = try XCTUnwrap(status.transactions.first)
            XCTAssertEqual(item.date, 7211)
            XCTAssertEqual(item.count, .init(amount: .init(value: -5, nanos: 21), currency: .stars))
            guard case let .peer(peer) = item.peer else { return XCTFail("Expected resolved transaction peer") }
            XCTAssertEqual(peer.id, PeerId(42))
            XCTAssertEqual(item.paidMessageId, MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: 78))
            XCTAssertEqual((item.photo?.resource as? HttpReferenceMediaResource)?.url, photoURL)
            XCTAssertEqual(item.photo?.mimeType, "image/png")
            XCTAssertEqual(item.photo?.size, 174)
            XCTAssertEqual(item.media.count, 1)
            let media = try XCTUnwrap(item.media.first as? TelegramMediaContact)
            XCTAssertEqual(media.phoneNumber, "+15550100042")
            XCTAssertEqual(media.firstName, "Contact")
            XCTAssertEqual(media.lastName, "Fixture")
            XCTAssertEqual(media.peerId, PeerId(42))
            XCTAssertNil(media.vCardData)
            guard case let .unique(gift)? = item.starGift else { return XCTFail("Expected the ledger gift") }
            XCTAssertEqual(gift.id, 91)
            XCTAssertEqual(gift.slug, "ledger-gift")
            XCTAssertEqual(gift.availability, .init(issued: 3, total: 10))
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(42)) as? TelegramUser)?.firstName }), "Receipt Owner")
            let payloads: [Data] = [wireWords(0x4ea9b3bf, 0) + edgeStarsInputPeer(1000)]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testCheckoutReturnsFirstSubscriptionPeerAndMessageReferenceForUnsavedGift() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let send = "payments.sendStarsForm"
            func result(_ updates: [Data] = [], chats: [Data] = []) -> Data {
                wireWords(0x4e5f810d, 0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector(chats) + wireWords(7200, 0)
            }
            func group(_ id: Int64) -> Data {
                wireWords(0x41cbf256, 0) + wireLong(id) + edgeStarsText("Subscriber Group") + wireWords(0x37c1011c, 3, 7200, 1)
            }

            let gift = wireWords(0xc6f3afb3, 0) + wireLong(91) + wireLong(21) + edgeStarsText("Receipt Gift") + edgeStarsText("receipt-gift") + wireWords(11)
                + wireVector([]) + wireWords(3, 10)
            var receipt = wireWords(0x1f2b0afd, 0x7a800e0a, 2, 71) + edgeStarsPeer(42) + wireWords(7200, 0x7e1c1187, 0x6963d)
            receipt += gift + wireWords(7300) + wireLong(17) + wireWords(7400, 7500) + wireLong(18) + wireWords(7600)
            receipt += wireWords(0x751f3146) + edgeStarsText("Gift note") + wireVector([wireWords(0xbd610bc9, 0, 4)]) + wireWords(0, 0)
            transport.enqueue(send, [.value(result(chats: [group(321), group(322)])), .value(result()), .value(result([receipt]))])

            let subscription = BotPaymentInvoiceSource.starsChatSubscription(hash: "offline-invite")
            let subscribed = try awaitCheckout(payments.sendStarsPaymentForm(formId: 91, source: subscription))
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(321))
            guard case let .done(receiptMessageId, subscriptionPeerId, uniqueStarGift) = subscribed else { return XCTFail("Expected a completed subscription") }
            XCTAssertNil(receiptMessageId)
            XCTAssertEqual(subscriptionPeerId, groupId)
            XCTAssertNil(uniqueStarGift)

            let empty = try awaitCheckout(payments.sendStarsPaymentForm(formId: 92, source: subscription))
            guard case .done(receiptMessageId: nil, subscriptionPeerId: nil, uniqueStarGift: nil) = empty else {
                return XCTFail("Expected checkout without a subscription peer")
            }

            let reward = try awaitCheckout(payments.sendStarsPaymentForm(formId: 93, source: .slug("reward-invoice")))
            guard case let .done(nil, nil, rewardGift?) = reward else { return XCTFail("Expected unique gift output") }
            let message = MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: 71)
            XCTAssertEqual(rewardGift.reference, .message(messageId: message))
            guard case let .unique(unique) = rewardGift.gift else { return XCTFail("Expected unique gift") }
            XCTAssertEqual(unique.slug, "receipt-gift")
            XCTAssertEqual(rewardGift.date, 7200)
            XCTAssertEqual(rewardGift.text, "Gift note")
            XCTAssertEqual(rewardGift.entities, [.init(range: 0..<4, type: .Bold)])
            XCTAssertTrue(rewardGift.nameHidden)
            XCTAssertTrue(rewardGift.isRefunded)
            XCTAssertTrue(rewardGift.savedToProfile)
            XCTAssertFalse(rewardGift.pinnedToTop)
            XCTAssertEqual(rewardGift.canExportDate, 7300)
            XCTAssertEqual(rewardGift.transferStars, 17)
            XCTAssertEqual(rewardGift.canTransferDate, 7400)
            XCTAssertEqual(rewardGift.canResaleDate, 7500)
            XCTAssertEqual(rewardGift.dropOriginalDetailsStars, 18)
            XCTAssertEqual(rewardGift.canCraftAt, 7600)

            let inviteInvoice = wireWords(0x34e793f1) + edgeStarsText("offline-invite")
            let slugInvoice = wireWords(0xc326caef) + edgeStarsText("reward-invoice")
            let payloads: [Data] = [
                wireWords(0x7998c914) + wireLong(91) + inviteInvoice,
                wireWords(0x7998c914) + wireLong(92) + inviteInvoice,
                wireWords(0x7998c914) + wireLong(93) + slugInvoice
            ]
            XCTAssertEqual(transport.payloads(send), payloads)
        }
    }

    private func awaitCheckout(_ signal: Signal<SendBotPaymentResult, SendBotPaymentFormError>) throws -> SendBotPaymentResult {
        let arrived = expectation(description: "Checkout returned")
        let value = Atomic<SendBotPaymentResult?>(value: nil)
        let subscription = signal.start(next: { result in
            _ = value.swap(result)
            arrived.fulfill()
        }, error: { error in
            XCTFail("Unexpected payment failure: (error)")
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return try XCTUnwrap(value.with { $0 })
    }

    func testTopUpGiftAndSubscriptionCodecsPreserveCurrentAndLegacyWidths() throws {
        let decode = JSONDecoder()
        let encode = JSONEncoder()
        let topUp = try decode.decode(StarsTopUpOption.self, from: Data(#"{"count":9007199254740993,"currency":"JPY","amount":9007199254740995}"#.utf8))
        XCTAssertEqual(topUp.count, 9_007_199_254_740_993)
        XCTAssertEqual(topUp.amount, 9_007_199_254_740_995)
        XCTAssertEqual(topUp.currency, "JPY")
        XCTAssertFalse(topUp.isExtended)
        XCTAssertNil(topUp.storeProductId)
        let currentTopUp = StarsTopUpOption(count: 77, storeProductId: "offline.topup", currency: "CHF", amount: 6500, isExtended: true)
        XCTAssertEqual(try decode.decode(StarsTopUpOption.self, from: encode.encode(currentTopUp)), currentTopUp)

        let legacyGift = try decode.decode(StarsGiftOption.self, from: Data(#"{"count":28,"currency":"USD","amount":177}"#.utf8))
        XCTAssertEqual(legacyGift, .init(count: 28, storeProductId: nil, currency: "USD", amount: 177, isExtended: false))
        let currentGift = StarsGiftOption(count: 83, storeProductId: "offline.gift", currency: "CHF", amount: 8809, isExtended: true)
        XCTAssertEqual(try decode.decode(StarsGiftOption.self, from: encode.encode(currentGift)), currentGift)

        let legacyPricing = try decode.decode(StarsSubscriptionPricing.self, from: Data(#"{"period":300,"amount":9007199254740993,"starsAmount":{"value":4,"nanos":9}}"#.utf8))
        XCTAssertEqual(legacyPricing.period, 300)
        XCTAssertEqual(legacyPricing.amount, .init(value: 9_007_199_254_740_993, nanos: 0))
        let precise = StarsSubscriptionPricing(period: 2_592_000, amount: .init(value: 9_007_199_254_740_995, nanos: 998_777_222))
        let storage = try encode.encode(precise)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: storage) as? [String: Any])
        XCTAssertEqual(Set(keys.keys), ["period", "starsAmount"])
        XCTAssertEqual(try decode.decode(StarsSubscriptionPricing.self, from: storage), precise)
    }
}
