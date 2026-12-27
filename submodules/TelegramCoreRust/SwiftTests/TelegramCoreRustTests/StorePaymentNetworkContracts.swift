import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func storePaymentString(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func storePaymentStrings(_ texts: [String]) -> Data {
    texts.reduce(into: Data()) { $0 += storePaymentString($1) }
}

private func storePaymentUser(_ id: Int64) -> Data {
    wireWords(0xf21158c6) + wireLong(id) + wireLong(id + 1000)
}

private func storePaymentPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

final class StorePaymentNetworkContracts: OfflineAccountCase {
    private enum Outcome<Value, Failure> {
        case values([Value])
        case failure(Failure)
    }

    private func observe<Value, Failure>(_ signal: Signal<Value, Failure>) throws -> Outcome<Value, Failure> {
        let ended = expectation(description: "Payment signal ended")
        let values = Atomic<[Value]>(value: [])
        let result = Atomic<Outcome<Value, Failure>?>(value: nil)
        let subscription = signal.start(next: { value in
            _ = values.modify { $0 + [value] }
        }, error: { error in
            _ = result.swap(.failure(error))
            ended.fulfill()
        }, completed: {
            _ = result.swap(.values(values.with { $0 }))
            ended.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ended], timeout: 5)
        return try XCTUnwrap(result.with { $0 })
    }

    private func storeValue<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString = #filePath, line: UInt = #line) throws -> Value {
        switch try observe(signal) {
        case let .values(values):
            XCTAssertEqual(values.count, 1, file: file, line: line)
            return try XCTUnwrap(values.first, file: file, line: line)
        case let .failure(error):
            XCTFail("Unexpected failure: \(error)", file: file, line: line)
            throw NSError(domain: "StorePaymentNetworkContracts", code: 1)
        }
    }

    private func storeFailure<Value, Failure>(_ signal: Signal<Value, Failure>, file: StaticString = #filePath, line: UInt = #line) throws -> Failure {
        switch try observe(signal) {
        case .values:
            XCTFail("Expected payment failure", file: file, line: line)
            throw NSError(domain: "StorePaymentNetworkContracts", code: 2)
        case let .failure(error):
            return error
        }
    }

    func testOnrampProvidersCurrenciesAndAvailabilityPreserveFlagsAndOrder() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let providers = "payments.getOnrampProviders"
            let currencies = "payments.getOnrampBaseCurrencies"
            let availability = "payments.getOnrampAvailability"
            func provider(_ flags: UInt32, _ id: String, _ name: String, _ currencies: [String]) -> Data {
                wireWords(0x0dc27582, flags) + storePaymentStrings([id, name]) + wireVector(currencies.map(storePaymentString))
            }
            let response = wireVector([
                provider(1, "base", "Base", ["TON", "USDT"]),
                provider(2, "limits", "Limits", ["USDT"]),
                provider(4, "quote", "Quote", ["TON", "TON"]),
                provider(0, "basic", "Basic", [])
            ])
            let methods = wireVector([wireWords(0x9ec8c6a8, 1) + storePaymentString("card"), wireWords(0x9ec8c6a8, 0) + storePaymentString("bank")])
            transport.enqueue(providers, [.value(response), .value(wireVector([])), .error("PROVIDERS_UNAVAILABLE")])
            transport.enqueue(currencies, [.value(wireVector(["CHF", "USD", "CHF"].map(storePaymentString))), .error("CURRENCY_UNAVAILABLE")])
            transport.enqueue(availability, [
                .value(wireWords(0xf9c84973, 5) + storePaymentStrings(["US", "CA"]) + methods),
                .value(wireWords(0xf9c84973, 2) + storePaymentString("CH") + wireVector([])),
                .error("AVAILABILITY_UNAVAILABLE")
            ])

            XCTAssertEqual(try storeValue(payments.getOnrampProviders()), [
                .init(id: "base", name: "Base", cryptoCurrencies: ["TON", "USDT"], supportsBaseCurrencies: true, supportsLimits: false, supportsQuote: false),
                .init(id: "limits", name: "Limits", cryptoCurrencies: ["USDT"], supportsBaseCurrencies: false, supportsLimits: true, supportsQuote: false),
                .init(id: "quote", name: "Quote", cryptoCurrencies: ["TON", "TON"], supportsBaseCurrencies: false, supportsLimits: false, supportsQuote: true),
                .init(id: "basic", name: "Basic", cryptoCurrencies: [], supportsBaseCurrencies: false, supportsLimits: false, supportsQuote: false)
            ])
            XCTAssertEqual(try storeValue(payments.getOnrampProviders(cryptoCurrency: "TON")), [])
            XCTAssertEqual(try storeFailure(payments.getOnrampProviders(cryptoCurrency: "")), .generic)
            XCTAssertEqual(try storeValue(payments.getOnrampBaseCurrencies(provider: "base", cryptoCurrency: "TON")), ["CHF", "USD", "CHF"])
            XCTAssertEqual(try storeFailure(payments.getOnrampBaseCurrencies(provider: "base", cryptoCurrency: "USDT")), .generic)

            let regional = try storeValue(payments.getOnrampAvailability(provider: "base", cryptoCurrency: "TON"))
            XCTAssertEqual(regional, .init(isAllowed: true, isBuyAllowed: false, countryCode: "US", state: "CA", methods: [
                .init(paymentMethod: "card", isAvailable: true), .init(paymentMethod: "bank", isAvailable: false)
            ]))
            let supported = try storeValue(payments.getOnrampAvailability(provider: "base", cryptoCurrency: "TON", baseCurrency: "CHF"))
            XCTAssertEqual(supported, .init(isAllowed: false, isBuyAllowed: true, countryCode: "CH", state: nil, methods: []))
            XCTAssertEqual(try storeFailure(payments.getOnrampAvailability(provider: "base", cryptoCurrency: "TON", baseCurrency: "")), .generic)
            let providerPayloads: [Data] = [
                wireWords(0x3f3e00dc, 0),
                wireWords(0x3f3e00dc, 1) + storePaymentString("TON"),
                wireWords(0x3f3e00dc, 1) + storePaymentString("")
            ]
            let currencyPayloads: [Data] = ["TON", "USDT"].map { wireWords(0x1c8bedf3) + storePaymentStrings(["base", $0]) }
            let availabilityPayloads: [Data] = [
                wireWords(0x2ec29951, 0) + storePaymentStrings(["base", "TON"]),
                wireWords(0x2ec29951, 1) + storePaymentStrings(["base", "TON", "CHF"]),
                wireWords(0x2ec29951, 1) + storePaymentStrings(["base", "TON", ""])
            ]
            XCTAssertEqual(transport.payloads(providers), providerPayloads)
            XCTAssertEqual(transport.payloads(currencies), currencyPayloads)
            XCTAssertEqual(transport.payloads(availability), availabilityPayloads)
        }
    }

    func testOnrampPreservesDecimalStringsAndSelectsTheRequestedQuoteAmount() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let limits = "payments.getOnrampLimits"
            let quotes = "payments.getOnrampQuote"
            let fields = ["CHF", "9007199254740993.000", "TON", "0.012340000", "1.00004", "0.01", "0.002", "0.000000005", "9007199254740993.012", "card"]
            let limitFields = ["CHF", "0001.20", "9007199254740993", "0.000000001", "10000000000000000.00", "bank"]
            let limitPayload = wireWords(0x7be2677e) + storePaymentStrings(limitFields)
            let quotePayload = wireWords(0x7a8011e9) + storePaymentStrings(fields) + wireWords(9220)
            transport.enqueue(limits, [.value(limitPayload), .value(limitPayload), .error("LIMITS_UNAVAILABLE")])
            transport.enqueue(quotes, [.value(quotePayload), .value(quotePayload), .value(quotePayload), .error("QUOTE_UNAVAILABLE")])
            let expectedLimits = OnrampLimits(baseCurrency: "CHF", baseMinAmount: "0001.20", baseMaxAmount: "9007199254740993", cryptoMinAmount: "0.000000001", cryptoMaxAmount: "10000000000000000.00", paymentMethod: "bank")
            XCTAssertEqual(try storeValue(payments.getOnrampLimits(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF")), expectedLimits)
            XCTAssertEqual(try storeValue(payments.getOnrampLimits(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", paymentMethod: "bank")), expectedLimits)
            XCTAssertEqual(try storeFailure(payments.getOnrampLimits(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", paymentMethod: "")), .generic)

            let expectedQuote = OnrampQuote(baseCurrency: "CHF", baseAmount: "9007199254740993.000", cryptoCurrency: "TON", cryptoAmount: "0.012340000",
                cryptoPrice: "1.00004", feeAmount: "0.01", extraFeeAmount: "0.002", networkFeeAmount: "0.000000005", totalAmount: "9007199254740993.012", paymentMethod: "card", expiresDate: 9220)
            XCTAssertEqual(try storeValue(payments.getOnrampQuote(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", amount: .base("0003.400"))), expectedQuote)
            XCTAssertEqual(try storeValue(payments.getOnrampQuote(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", amount: .crypto("0.000000009"), paymentMethod: "card")), expectedQuote)
            XCTAssertEqual(try storeValue(payments.getOnrampQuote(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", amount: .base("2.00"), paymentMethod: "bank")), expectedQuote)
            XCTAssertEqual(try storeFailure(payments.getOnrampQuote(provider: "fixture", cryptoCurrency: "TON", baseCurrency: "CHF", amount: .crypto("1.00"))), .generic)

            let prefix = storePaymentStrings(["fixture", "TON", "CHF"])
            let limitRequests: [Data] = [wireWords(0x80e851fd, 0) + prefix, wireWords(0x80e851fd, 1) + prefix + storePaymentString("bank"), wireWords(0x80e851fd, 1) + prefix + storePaymentString("")]
            let quoteRequests: [Data] = [
                wireWords(0xe06645fa, 1) + prefix + storePaymentString("0003.400"),
                wireWords(0xe06645fa, 6) + prefix + storePaymentStrings(["0.000000009", "card"]),
                wireWords(0xe06645fa, 5) + prefix + storePaymentStrings(["2.00", "bank"]),
                wireWords(0xe06645fa, 2) + prefix + storePaymentString("1.00")
            ]
            XCTAssertEqual(transport.payloads(limits), limitRequests)
            XCTAssertEqual(transport.payloads(quotes), quoteRequests)
        }
    }

    func testOnrampSessionSerializesEachOptionalFieldAndMapsServerFailure() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let method = "payments.createOnrampSession"
            let address = "fixture-destination"
            let fields = ["card", "USD", "0100.00", "gift 🚀", "dark", "https://fixture.invalid/success", "https://fixture.invalid/failure"]
            let response = wireWords(0xd1e42e24) + storePaymentStrings(["provider-returned", "session-1", "https://fixture.invalid/session"]) + wireWords(9500)
            transport.enqueue(method, Array(repeating: .value(response), count: 9) + [.error("SESSION_REJECTED")])
            let expected = OnrampSession(provider: "provider-returned", sessionId: "session-1", url: "https://fixture.invalid/session", expiresDate: 9500)
            let sparse: [[String?]] = fields.indices.map { index in fields.indices.map { $0 == index ? fields[index] : nil } }
            let variants = [Array<String?>(repeating: nil, count: 7)] + sparse + [fields.map(Optional.some)]
            for options in variants {
                XCTAssertEqual(try storeValue(payments.createOnrampSession(provider: "fixture", cryptoCurrency: "TON", address: address,
                    paymentMethod: options[0], baseCurrency: options[1], baseAmount: options[2], memo: options[3], theme: options[4],
                    successReturnUrl: options[5], failReturnUrl: options[6])), expected)
            }
            XCTAssertEqual(try storeFailure(payments.createOnrampSession(provider: "fixture", cryptoCurrency: "TON", address: address)), .generic)
            let prefix = storePaymentStrings(["fixture", "TON", address])
            let basic = wireWords(0xa2197cf6, 0) + prefix
            let single: [Data] = fields.enumerated().map { index, field in wireWords(0xa2197cf6, UInt32(1) << index) + prefix + storePaymentString(field) }
            let payloads: [Data] = [basic] + single + [wireWords(0xa2197cf6, 127) + prefix + storePaymentStrings(fields), basic]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    private func seedPaymentPeers(_ account: Account) throws -> PeerId {
        try seedUsers([41, 42], in: account)
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(530))
        let group = TelegramGroup(id: groupId, title: "Fixture Group", photo: [], participantCount: 6, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let noAccessHash = TelegramUser(id: PeerId(43), accessHash: nil, firstName: "No Hash", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [group, noAccessHash], update: { _, updated in updated })
        })
        return groupId
    }

    func testStoreEligibilityDistinguishesSubscriptionFlagsAndResolvesRecipients() throws {
        try withAccount { account, transport in
            let groupId = try seedPaymentPeers(account)
            let payments = TelegramEngine(account: account).payments
            let method = "payments.canPurchaseStore"
            let large: Int64 = 9_007_199_254_740_993
            let usd = storePaymentString("USD")
            let jpy = storePaymentString("JPY")
            let phone = "+15550109999"
            let auth = storePaymentStrings([phone, "fixture-hash"]) + wireWords(180) + usd + wireLong(large)
            let samples: [(AppStoreTransactionPurpose, Data, ScriptedEngine.Reply, Bool)] = [
                (.subscription, wireWords(0xa6751e66, 0), .value(wireWords(0x997275b5)), true),
                (.upgrade, wireWords(0xa6751e66, 2), .value(wireWords(0xbc799737)), false),
                (.restore, wireWords(0xa6751e66, 1), .rpcError(406, "STORE_NOT_AVAILABLE"), false),
                (.gift(peerId: PeerId(41), currency: "USD", amount: large), wireWords(0x616f7fe8) + storePaymentUser(41) + usd + wireLong(large), .value(wireWords(0x997275b5)), true),
                (.stars(count: large, currency: "JPY", amount: 17, peerId: nil), wireWords(0xf9a2a6cb, 0) + wireLong(large) + jpy + wireLong(17), .value(wireWords(0x997275b5)), true),
                (.stars(count: large, currency: "JPY", amount: 17, peerId: PeerId(41)), wireWords(0xf9a2a6cb, 1) + wireLong(large) + jpy + wireLong(17) + storePaymentPeer(41), .value(wireWords(0x997275b5)), true),
                (.stars(count: large, currency: "JPY", amount: 17, peerId: PeerId(43)), wireWords(0xf9a2a6cb, 0) + wireLong(large) + jpy + wireLong(17), .value(wireWords(0xbc799737)), false),
                (.starsGift(peerId: PeerId(42), count: large, currency: "JPY", amount: 37), wireWords(0x1d741ef7) + storePaymentUser(42) + wireLong(large) + jpy + wireLong(37), .value(wireWords(0x997275b5)), true),
                (.authCode(restore: false, phoneNumber: phone, phoneCodeHash: "fixture-hash", premiumDays: 180, currency: "USD", amount: large), wireWords(0x3fc18057, 0) + auth, .value(wireWords(0x997275b5)), true),
                (.authCode(restore: true, phoneNumber: phone, phoneCodeHash: "fixture-hash", premiumDays: 180, currency: "USD", amount: large), wireWords(0x3fc18057, 1) + auth, .value(wireWords(0xbc799737)), false)
            ]
            transport.enqueue(method, samples.map { $0.2 })
            for (purpose, _, _, expected) in samples {
                XCTAssertEqual(try storeValue(payments.canPurchasePremium(purpose: purpose)), expected)
            }
            let invalidPurposes: [AppStoreTransactionPurpose] = [
                .gift(peerId: groupId, currency: "USD", amount: 20),
                .starsGift(peerId: PeerId(43), count: 30, currency: "USD", amount: 20)
            ]
            for purpose in invalidPurposes {
                guard case let .values(values) = try observe(payments.canPurchasePremium(purpose: purpose)) else {
                    return XCTFail("Expected completion without eligibility")
                }
                XCTAssertEqual(values, [])
            }
            let payloads: [Data] = samples.map { wireWords(0x4fdc5ea7) + $0.1 }
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testPremiumGiftCodeCompactsRecipientsAndSeparatesBoostAndMessageFlags() throws {
        try withAccount { account, transport in
            let group = try seedPaymentPeers(account)
            let payments = TelegramEngine(account: account).payments
            let method = "payments.canPurchaseStore"
            let users = [PeerId(42), PeerId(99), group, PeerId(41), PeerId(42), PeerId(43)]
            let amount: Int64 = 9_007_199_254_740_995
            let note = "Gift 🚀"
            let entities = [MessageTextEntity(range: 0..<4, type: .Bold)]
            let cases: [(AppStoreTransactionPurpose, Data)] = [
                (.giftCode(peerIds: users, boostPeer: group, currency: "CHF", amount: amount, text: note, entities: entities),
                    wireWords(0xfb790393, 3) + wireVector([storePaymentUser(42), storePaymentUser(41), storePaymentUser(42)]) + wireWords(0x35a95cb9) + wireLong(530)
                    + storePaymentString("CHF") + wireLong(amount) + wireWords(0x751f3146) + storePaymentString(note) + wireVector([wireWords(0xbd610bc9, 0, 4)])),
                (.giftCode(peerIds: [PeerId(99)], boostPeer: PeerId(99), currency: "CHF", amount: 17, text: "", entities: entities),
                    wireWords(0xfb790393, 0) + wireVector([]) + storePaymentString("CHF") + wireLong(17)),
                (.giftCode(peerIds: [PeerId(41)], boostPeer: nil, currency: "JPY", amount: 24, text: "Plain", entities: nil),
                    wireWords(0xfb790393, 2) + wireVector([storePaymentUser(41)]) + storePaymentString("JPY") + wireLong(24)
                    + wireWords(0x751f3146) + storePaymentString("Plain") + wireVector([])),
                (.giftCode(peerIds: [PeerId(41)], boostPeer: PeerId(42), currency: "USD", amount: 99, text: nil, entities: nil),
                    wireWords(0xfb790393, 1) + wireVector([storePaymentUser(41)]) + storePaymentPeer(42) + storePaymentString("USD") + wireLong(99))
            ]
            transport.enqueue(method, Array(repeating: .value(wireWords(0x997275b5)), count: cases.count))
            for (purpose, _) in cases {
                XCTAssertTrue(try storeValue(payments.canPurchasePremium(purpose: purpose)))
            }
            let payloads: [Data] = cases.map { wireWords(0x4fdc5ea7) + $0.1 }
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testStoreGiveawaysEncodeRichAndMinimalPurposesAndRejectMissingBoostPeer() throws {
        try withAccount { account, transport in
            let group = try seedPaymentPeers(account)
            let payments = TelegramEngine(account: account).payments
            let method = "payments.canPurchaseStore"
            let amount: Int64 = 9_007_199_254_740_993
            let randomId: Int64 = -9_007_199_254_740_995
            let stars: Int64 = 9_007_199_254_740_997
            let date: Int32 = 9180
            let countries = ["CH", "US"]
            let additional = [PeerId(42), PeerId(99), PeerId(41), PeerId(42), PeerId(43)]
            let groupEntry = wireWords(0x35a95cb9) + wireLong(530)
            let tail = wireLong(randomId) + wireWords(UInt32(date)) + storePaymentString("CHF") + wireLong(amount)
            let rich = wireVector([storePaymentPeer(42), storePaymentPeer(41), storePaymentPeer(42)])
                + wireVector(countries.map(storePaymentString)) + storePaymentString("Extra prizes")
            let premiumRich = AppStoreTransactionPurpose.giveaway(boostPeer: group, additionalPeerIds: additional, countries: countries, onlyNewSubscribers: true,
                showWinners: true, prizeDescription: "Extra prizes", randomId: randomId, untilDate: date, currency: "CHF", amount: amount)
            let premiumMinimal = AppStoreTransactionPurpose.giveaway(boostPeer: group, additionalPeerIds: [PeerId(99)], countries: [], onlyNewSubscribers: false,
                showWinners: false, prizeDescription: nil, randomId: randomId, untilDate: date, currency: "CHF", amount: amount)
            let starsRich = AppStoreTransactionPurpose.starsGiveaway(stars: stars, boostPeer: group, additionalPeerIds: additional, countries: countries,
                onlyNewSubscribers: true, showWinners: true, prizeDescription: "Extra prizes", randomId: randomId, untilDate: date, currency: "CHF", amount: amount, users: 11)
            let starsMinimal = AppStoreTransactionPurpose.starsGiveaway(stars: stars, boostPeer: group, additionalPeerIds: [], countries: [],
                onlyNewSubscribers: false, showWinners: false, prizeDescription: nil, randomId: randomId, untilDate: date, currency: "CHF", amount: amount, users: 3)
            transport.enqueue(method, Array(repeating: .value(wireWords(0x997275b5)), count: 4))
            for purpose in [premiumRich, premiumMinimal, starsRich, starsMinimal] {
                XCTAssertTrue(try storeValue(payments.canPurchasePremium(purpose: purpose)))
            }

            let missingPremium = AppStoreTransactionPurpose.giveaway(boostPeer: PeerId(99), additionalPeerIds: [], countries: [], onlyNewSubscribers: false,
                showWinners: false, prizeDescription: nil, randomId: randomId, untilDate: date, currency: "CHF", amount: amount)
            let missingStars = AppStoreTransactionPurpose.starsGiveaway(stars: stars, boostPeer: PeerId(43), additionalPeerIds: [], countries: [],
                onlyNewSubscribers: false, showWinners: false, prizeDescription: nil, randomId: randomId, untilDate: date, currency: "CHF", amount: amount, users: 3)
            for purpose in [missingPremium, missingStars] {
                guard case let .values(values) = try observe(payments.canPurchasePremium(purpose: purpose)) else {
                    return XCTFail("Expected completion without a valid boost peer")
                }
                XCTAssertEqual(values, [])
            }
            let prefix = wireWords(0x4fdc5ea7)
            let payloads: [Data] = [
                prefix + wireWords(0x160544ca, 31) + groupEntry + rich + tail,
                prefix + wireWords(0x160544ca, 2) + groupEntry + wireVector([]) + tail,
                prefix + wireWords(0x751f08fa, 31) + wireLong(stars) + groupEntry + rich + tail + wireWords(11),
                prefix + wireWords(0x751f08fa, 0) + wireLong(stars) + groupEntry + tail + wireWords(3)
            ]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testAssignAppStoreReceiptSendsBinaryReceiptAndDistinguishesErrorCodes() throws {
        try withAccount { account, transport in
            let payments = TelegramEngine(account: account).payments
            let method = "payments.assignAppStoreTransaction"
            let receipt = Data((0...255).map(UInt8.init))
            let short = Data([0, 255, 128])
            let updates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
            transport.enqueue(method, [.value(updates), .rpcError(406, "FIXTURE_POLICY"), .rpcError(400, "FIXTURE_POLICY")])
            XCTAssertTrue(try terminal(payments.sendAppStoreReceipt(receipt: receipt, purpose: .subscription)))
            guard case .serverProvided = try storeFailure(payments.sendAppStoreReceipt(receipt: short, purpose: .restore)) else {
                return XCTFail("Expected the server-provided error")
            }
            guard case .generic = try storeFailure(payments.sendAppStoreReceipt(receipt: short, purpose: .upgrade)) else {
                return XCTFail("Expected the generic error")
            }
            let prefix = wireWords(0x80ed747d)
            let shortBytes = Data([3, 0, 255, 128])
            let payloads: [Data] = [
                prefix + wireWords(0x000100fe) + receipt + wireWords(0xa6751e66, 0),
                prefix + shortBytes + wireWords(0xa6751e66, 1),
                prefix + shortBytes + wireWords(0xa6751e66, 2)
            ]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testUnauthorizedReceiptDeliversUpdatesAndMapsFailures() throws {
        try withAccount { account, transport in
            let method = "payments.assignAppStoreTransaction"
            let delivered = expectation(description: "Receipt updates were delivered")
            delivered.expectedFulfillmentCount = 2
            let observations = Atomic<[String]>(value: [])
            let stateManager = UnauthorizedAccountStateManager(network: account.network, updateLoginToken: {
                _ = observations.modify { $0 + ["login-token"] }
                delivered.fulfill()
            }, updateSentCode: { _ in
                XCTFail("Unexpected phone update")
            }, displayServiceNotification: { text in
                _ = observations.modify { $0 + [text] }
                delivered.fulfill()
            })
            stateManager.reset()
            let note = "Fixture receipt confirmation"
            let hidden = wireWords(0xebe46819, 0) + storePaymentStrings(["receipt", "Hidden"]) + wireWords(0x3ded6320) + wireVector([])
            let visible = wireWords(0xebe46819, 1) + storePaymentStrings(["receipt", note]) + wireWords(0x3ded6320) + wireVector([])
            let updates = wireWords(0x74ae4240) + wireVector([hidden, wireWords(0x564fe691), visible]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
            transport.enqueue(method, [.value(updates), .rpcError(406, "FIXTURE_POLICY"), .error("BAD_RECEIPT")])
            let auth = AppStoreTransactionPurpose.authCode(restore: true, phoneNumber: "+15550101123", phoneCodeHash: "receipt-fixture", premiumDays: 14, currency: "JPY", amount: 177)
            let receipt = Data([0xa5, 0x00])
            func assign(_ purpose: AppStoreTransactionPurpose) -> Signal<Never, AssignAppStoreTransactionError> {
                _internal_sendAppStoreReceipt(postbox: account.postbox, network: account.network, stateManager: stateManager, receipt: receipt, purpose: purpose)
            }
            XCTAssertTrue(try terminal(assign(auth)))
            wait(for: [delivered], timeout: 5)
            XCTAssertEqual(observations.with { $0 }, ["login-token", note])
            guard case .serverProvided = try storeFailure(assign(.restore)) else {
                return XCTFail("Expected the server-provided error")
            }
            guard case .generic = try storeFailure(assign(.subscription)) else {
                return XCTFail("Expected the generic error")
            }
            let prefix = wireWords(0x80ed747d) + Data([2, 0xa5, 0, 0])
            let authPurpose = wireWords(0x3fc18057, 1) + storePaymentStrings(["+15550101123", "receipt-fixture"])
                + wireWords(14) + storePaymentString("JPY") + wireLong(177)
            let payloads: [Data] = [prefix + authPurpose, prefix + wireWords(0xa6751e66, 1), prefix + wireWords(0xa6751e66, 0)]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }
}
