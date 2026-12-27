import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func paymentBytes(_ fields: Data...) -> Data {
    fields.reduce(Data(), +)
}

private func paymentText(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func paymentPeer(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(1000 + id)
}

private func paymentPrice(_ label: String, _ value: Int64) -> Data {
    wireWords(0xcb296bf8) + paymentText(label) + wireLong(value)
}

private let paymentSlug = wireWords(0xc326caef) + paymentText("order")
private let paymentBot = wireVector([wireWords(0xd3bc4b7a) + wireLong(71)])
private let paymentCaption = paymentText("Book") + paymentText("First edition")
private let paymentAddress = paymentBytes(wireWords(0x1e8caaeb), paymentText("Line 1"), paymentText(""),
                                          paymentText("Paris"), paymentText("IDF"), paymentText("FR"), paymentText("75001"))
private let paymentDetails = paymentBytes(wireWords(0x909c3f94, 15), paymentText("Léo"), paymentText("123"),
                                          paymentText("a@example.invalid"), paymentAddress)
private let paymentShipping = paymentBytes(wireWords(0xb6213cdf), paymentText("mail"), paymentText("Postal"),
                                           wireVector([paymentPrice("Box", 200), paymentPrice("Coupon", -30)]))
private let paymentInvoice = paymentBytes(wireWords(0x049ee584, 0xfff), paymentText("EUR"),
    wireVector([paymentPrice("Book", 1200), paymentPrice("Offer", -99)]),
    wireLong(500), wireVector([wireLong(100), wireLong(250)]), paymentText("https://example.invalid/terms"), wireWords(3600))
private let paymentStarInvoice = paymentBytes(wireWords(0x049ee584, 0), paymentText("XTR"),
    wireVector([paymentPrice("Base", 75), paymentPrice("Credit", -4)]))
private let paymentGiftForm = wireWords(0xb425cfe1) + wireLong(53) + paymentStarInvoice
private let paymentStarsForm = paymentBytes(wireWords(0x7bf6b15c, 0), wireLong(52), wireLong(71),
                                             paymentCaption, paymentStarInvoice, paymentBot)

private func paymentCardForm() -> Data {
    let method = wireWords(0x88f8f21b) + paymentText("https://example.invalid/bank") + paymentText("Bank")
    let card = wireWords(0xcdc27a1f) + paymentText("card-id") + paymentText("Visa 1234")
    return paymentBytes(wireWords(0xa0058751, 0x5f), wireLong(9_007_199_254_740_993), wireLong(71),
                        paymentCaption, paymentInvoice, wireLong(72), paymentText("https://example.invalid/pay"),
                        paymentText("provider"), wireWords(0x7d748d04), paymentText("{}"),
                        wireVector([method]), paymentDetails, wireVector([card]), paymentBot)
}

private func paidMessage(_ id: UInt32, slug: String? = nil, reply: UInt32? = nil) -> Data {
    var message = wireWords(0x1f2b0afd, 0x7a800e0a, reply == nil ? 2 : 10, id, 0x59511722) + wireLong(41)
    if let reply { message += wireWords(0xddb5ab75, 16, reply) }
    message += wireWords(7200, 0xc624b16e, slug == nil ? 0 : 1) + paymentText("EUR") + wireLong(1101)
    if let slug { message += paymentText(slug) }
    return message + wireWords(0, 0)
}

private func paidUpdates(_ messages: [Data], chats: [Data] = []) -> Data {
    paymentBytes(wireWords(0x4e5f810d, 0x74ae4240), wireVector(messages), wireVector([]), wireVector(chats), wireWords(7200, 0))
}

final class PaymentFormNetworkContracts: OfflineAccountCase {
    private let order = BotPaymentInvoiceSource.slug("order")
    private let details = BotPaymentRequestedInfo(name: "Léo", phone: "123", email: "a@example.invalid",
        shippingAddress: BotPaymentShippingAddress(streetLine1: "Line 1", streetLine2: "", city: "Paris",
                                                    state: "IDF", countryIso2: "FR", postCode: "75001"))
    private let empty = BotPaymentRequestedInfo(name: nil, phone: nil, email: nil, shippingAddress: nil)
    private let message = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 19)

    private func value<T, E>(_ signal: Signal<T, E>) throws -> T {
        let box = Atomic<T?>(value: nil)
        XCTAssertTrue(try terminal(signal |> map { item -> T in
            _ = box.swap(item)
            return item
        }))
        return try XCTUnwrap(box.with { $0 })
    }

    private func failure<T, E>(_ signal: Signal<T, E>) throws -> String {
        let box = Atomic<String?>(value: nil)
        XCTAssertFalse(try terminal(signal |> mapError { error -> E in
            _ = box.swap(String(describing: error))
            return error
        }))
        return try XCTUnwrap(box.with { $0 })
    }

    private func form(_ account: Account, _ source: BotPaymentInvoiceSource, theme: [String: Any]? = nil) -> Signal<BotPaymentForm, BotPaymentFormRequestError> {
        _internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
                                      source: source, themeParams: theme)
    }

    private func send(_ account: Account, _ source: BotPaymentInvoiceSource, _ credentials: BotPaymentCredentials,
                      info: String? = nil, shipping: String? = nil, tip: Int64? = nil) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> {
        _internal_sendBotPaymentForm(account: account, formId: 81, source: source, validatedInfoId: info,
                                    shippingOptionId: shipping, tipAmount: tip, credentials: credentials)
    }

    func testProviderFormMapsAllInvoiceFieldsSavedCredentialsAndThemedRequest() throws {
        try withAccount { account, engine in
            let method = "payments.getPaymentForm"
            engine.enqueue(method, [.value(paymentCardForm()), .value(paymentStarsForm), .value(paymentGiftForm)])
            let card = try value(form(account, order, theme: ["bg_color": 42]))
            XCTAssertEqual(card.id, 9_007_199_254_740_993)
            XCTAssertTrue(card.canSaveCredentials)
            XCTAssertTrue(card.passwordMissing)
            XCTAssertEqual(card.paymentBotId, PeerId(71))
            XCTAssertEqual(card.providerId, PeerId(72))
            XCTAssertEqual(card.url, "https://example.invalid/pay")
            XCTAssertEqual(card.nativeProvider?.name, "provider")
            XCTAssertEqual(card.nativeProvider?.params, "{}")
            XCTAssertEqual(card.savedInfo, details)
            XCTAssertEqual(card.savedCredentials, [.card(id: "card-id", title: "Visa 1234")])
            XCTAssertNotEqual(card.savedCredentials, [.card(id: "other", title: "Visa 1234")])
            XCTAssertEqual(card.additionalPaymentMethods.map(\.title), ["Bank"])
            XCTAssertEqual(card.additionalPaymentMethods.map(\.url), ["https://example.invalid/bank"])
            XCTAssertTrue(card.invoice.isTest)
            XCTAssertEqual(card.invoice.requestedFields, [.name, .phone, .email, .shippingAddress, .flexibleShipping,
                                                           .phoneAvailableToProvider, .emailAvailableToProvider])
            XCTAssertEqual(card.invoice.currency, "EUR")
            XCTAssertEqual(card.invoice.prices, [.init(label: "Book", amount: 1200), .init(label: "Offer", amount: -99)])
            XCTAssertEqual(card.invoice.tip?.max, 500)
            XCTAssertEqual(card.invoice.tip?.suggested, [100, 250])
            XCTAssertEqual(card.invoice.termsInfo?.termsUrl, "https://example.invalid/terms")
            XCTAssertEqual(card.invoice.termsInfo?.isRecurrent, true)
            XCTAssertEqual(card.invoice.subscriptionPeriod, 3600)
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(71))?.id }), PeerId(71))

            let stars = try value(form(account, order))
            let gift = try value(form(account, order))
            XCTAssertEqual(stars.id, 52)
            XCTAssertEqual(gift.id, 53)
            XCTAssertEqual(stars.paymentBotId, PeerId(71))
            XCTAssertNil(gift.paymentBotId)
            XCTAssertEqual(stars.invoice, gift.invoice)
            for item in [stars, gift] {
                XCTAssertFalse(item.canSaveCredentials)
                XCTAssertFalse(item.passwordMissing)
                XCTAssertNil(item.providerId)
                XCTAssertNil(item.savedInfo)
                XCTAssertNil(item.nativeProvider)
                XCTAssertNil(item.url)
                XCTAssertTrue(item.savedCredentials.isEmpty)
                XCTAssertTrue(item.additionalPaymentMethods.isEmpty)
                XCTAssertNil(item.invoice.tip)
                XCTAssertNil(item.invoice.termsInfo)
                XCTAssertNil(item.invoice.subscriptionPeriod)
                XCTAssertTrue(item.invoice.requestedFields.isEmpty)
            }
            let plain = wireWords(0x37148dbb, 0) + paymentSlug
            let expected: [Data] = [
                paymentBytes(wireWords(0x37148dbb, 1), paymentSlug, wireWords(0x7d748d04), paymentText(#"{"bg_color":42}"#)),
                plain, plain
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testInvoicePreviewDistinguishesProviderTotalsFromStarsAndGiftPriceSums() throws {
        try withAccount { account, engine in
            let method = "payments.getPaymentForm"
            engine.enqueue(method, [.value(paymentCardForm()), .value(paymentStarsForm), .value(paymentGiftForm),
                                    .error("SUBSCRIPTION_ALREADY_ACTIVE"), .error("NO_PAYMENT_NEEDED")])
            func preview() -> Signal<TelegramMediaInvoice, BotPaymentFormRequestError> {
                _internal_fetchBotPaymentInvoice(postbox: account.postbox, network: account.network, source: order)
            }
            let card = try value(preview())
            XCTAssertEqual(card.flags, [.isTest, .shippingAddressRequested])
            XCTAssertEqual(card.totalAmount, 0)
            XCTAssertEqual(card.subscriptionPeriod, 3600)
            XCTAssertEqual(card.currency, "EUR")
            let stars = try value(preview())
            let gift = try value(preview())
            XCTAssertEqual(stars.title, "Book")
            XCTAssertEqual(stars.description, "First edition")
            XCTAssertEqual(gift.title, "")
            XCTAssertEqual(gift.description, "")
            for item in [stars, gift] {
                XCTAssertEqual(item.totalAmount, 71)
                XCTAssertEqual(item.currency, "XTR")
                XCTAssertTrue(item.flags.isEmpty)
                XCTAssertNil(item.receiptMessageId)
                XCTAssertNil(item.subscriptionPeriod)
            }
            XCTAssertEqual(try failure(preview()), "alreadyActive")
            XCTAssertEqual(try failure(preview()), "generic")
            let expected: [Data] = Array(repeating: wireWords(0x37148dbb, 0) + paymentSlug, count: 5)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testFormErrorMappingRejectsInvalidOrOverflowingResaleTimeouts() throws {
        try withAccount { account, engine in
            let cases = [
                ("NO_PAYMENT_NEEDED", "noPaymentNeeded"), ("USER_DISALLOWED_STARGIFTS", "disallowedStarGift"),
                ("STARGIFT_RESELL_TOO_EARLY_2147483647", "starGiftResellTooEarly(2147483647)"),
                ("STARGIFT_RESELL_TOO_EARLY_2147483648", "generic"), ("STARGIFT_RESELL_TOO_EARLY_x", "generic"),
                ("STARGIFT_USER_USAGE_LIMITED", "starGiftUserLimit"), ("SUBSCRIPTION_ALREADY_ACTIVE", "generic")
            ]
            engine.enqueue("payments.getPaymentForm", cases.map { .error($0.0) })
            for (rpc, mapped) in cases {
                XCTAssertEqual(try failure(form(account, order)), mapped, rpc)
            }
        }
    }

    func testValidationEncodesAddressAndDistinguishesMissingAndEmptyShippingOptions() throws {
        try withAccount { account, engine in
            let method = "payments.validateRequestedInfo"
            let result = wireWords(0xd1451883, 3) + paymentText("details") + wireVector([paymentShipping])
            engine.enqueue(method, [.value(result), .value(wireWords(0xd1451883, 0)),
                                    .value(wireWords(0xd1451883, 2) + wireVector([]))])
            let validated = try value(_internal_validateBotPaymentForm(account: account, saveInfo: true, source: order, formInfo: details))
            XCTAssertEqual(validated.id, "details")
            let options = try XCTUnwrap(validated.shippingOptions)
            XCTAssertEqual(options.map(\.id), ["mail"])
            XCTAssertEqual(options.first?.title, "Postal")
            XCTAssertEqual(options.first?.prices, [.init(label: "Box", amount: 200), .init(label: "Coupon", amount: -30)])
            let absent = try value(_internal_validateBotPaymentForm(account: account, saveInfo: false, source: order, formInfo: empty))
            XCTAssertNil(absent.id)
            XCTAssertNil(absent.shippingOptions)
            let none = try value(_internal_validateBotPaymentForm(account: account, saveInfo: false, source: order, formInfo: empty))
            XCTAssertEqual(none.shippingOptions, [])
            let minimal = wireWords(0xb6c8f12b, 0) + paymentSlug + wireWords(0x909c3f94, 0)
            let expected: [Data] = [wireWords(0xb6c8f12b, 1) + paymentSlug + paymentDetails, minimal, minimal]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testValidationAndCheckoutErrorsPreserveFieldAndProcessingFailureReasons() throws {
        try withAccount { account, engine in
            let invalid = [
                ("SHIPPING_NOT_AVAILABLE", "shippingNotAvailable"), ("ADDRESS_STATE_INVALID", "addressStateInvalid"),
                ("ADDRESS_POSTCODE_INVALID", "addressPostcodeInvalid"), ("ADDRESS_CITY_INVALID", "addressCityInvalid"),
                ("REQ_INFO_NAME_INVALID", "nameInvalid"), ("REQ_INFO_EMAIL_INVALID", "emailInvalid"),
                ("REQ_INFO_PHONE_INVALID", "phoneInvalid"), ("UNKNOWN", "generic")
            ]
            engine.enqueue("payments.validateRequestedInfo", invalid.map { .error($0.0) })
            for (rpc, mapped) in invalid {
                let validation = _internal_validateBotPaymentForm(account: account, saveInfo: false, source: order, formInfo: details)
                XCTAssertEqual(try failure(validation), mapped, rpc)
            }
            let checkout = [
                ("BOT_PRECHECKOUT_FAILED", "precheckoutFailed"), ("PAYMENT_FAILED", "paymentFailed"),
                ("INVOICE_ALREADY_PAID", "alreadyPaid"), ("OTHER", "generic")
            ]
            engine.enqueue("payments.sendPaymentForm", checkout.map { .error($0.0) })
            for (rpc, mapped) in checkout {
                XCTAssertEqual(try failure(send(account, order, .generic(data: "{}", saveOnServer: false))), mapped, rpc)
            }
            let request = paymentBytes(wireWords(0x2d03522f, 0), wireLong(81), paymentSlug,
                                       wireWords(0x3417d728, 0, 0x7d748d04), paymentText("{}"))
            let expected: [Data] = Array(repeating: request, count: checkout.count)
            XCTAssertEqual(engine.payloads("payments.sendPaymentForm"), expected)
        }
    }

    func testCheckoutCredentialsWireLayoutAndReceiptSelectionBySlugAndReply() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.sendPaymentForm"
            let verify = "https://example.invalid/verify"
            let group = wireWords(0x6592a1a7) + wireLong(73) + paymentText("Club")
            engine.enqueue(method, [
                .value(wireWords(0xd8411139) + paymentText(verify)),
                .value(paidUpdates([paidMessage(70, slug: "order"), paidMessage(71, slug: "wrong")])),
                .value(paidUpdates([paidMessage(72, reply: 19), paidMessage(73, reply: 20)])),
                .value(paidUpdates([], chats: [group]))
            ])
            let generic = BotPaymentCredentials.generic(data: "{}", saveOnServer: true)
            let verification = try value(send(account, order, generic, info: "details", shipping: "mail", tip: 0))
            guard case let .externalVerificationRequired(url) = verification else { return XCTFail("Expected verification") }
            XCTAssertEqual(url, verify)
            let saved = BotPaymentCredentials.saved(id: "card", tempPassword: Data([0, 255, 8]))
            let slug = try value(send(account, order, saved))
            let apple = try value(send(account, .message(message), .applePay(data: "{}")))
            let subscription = try value(send(account, .starsChatSubscription(hash: "club"), generic))
            guard case let .done(slugId, _, _) = slug, case let .done(replyId, _, _) = apple,
                  case let .done(receipt, subscriptionId, _) = subscription else { return XCTFail("Expected completed checkouts") }
            XCTAssertEqual(slugId, MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 70))
            XCTAssertEqual(replyId, MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: 72))
            XCTAssertNil(receipt)
            XCTAssertEqual(subscriptionId, PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(73)))
            let plain = wireWords(0x2d03522f, 0) + wireLong(81)
            let savedCard = wireWords(0x3417d728, 1, 0x7d748d04) + paymentText("{}")
            let expected: [Data] = [
                paymentBytes(wireWords(0x2d03522f, 7), wireLong(81), paymentSlug, paymentText("details"), paymentText("mail"), savedCard, wireLong(0)),
                paymentBytes(plain, paymentSlug, wireWords(0xc10eb2cf), paymentText("card"), Data([3, 0, 255, 8])),
                paymentBytes(plain, wireWords(0xc5b56859), paymentPeer(41), wireWords(19, 0x0aa1c39f, 0x7d748d04), paymentText("{}")),
                paymentBytes(plain, wireWords(0x34e793f1), paymentText("club"), savedCard)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testProviderAndStarsReceiptsExposeDifferentMetadataAndPersistReturnedBot() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getPaymentReceipt"
            let card = paymentBytes(wireWords(0x70c4fe03, 11, 200), wireLong(71), wireLong(72), paymentCaption,
                                    paymentInvoice, paymentDetails, paymentShipping, wireLong(25), paymentText("EUR"),
                                    wireLong(1296), paymentText("Visa 1234"), paymentBot)
            let stars = paymentBytes(wireWords(0xdabbf83a, 0, 201), wireLong(71), paymentCaption, paymentStarInvoice,
                                     paymentText("XTR"), wireLong(71), paymentText("transaction-4"), paymentBot)
            engine.enqueue(method, [.value(card), .value(stars), .error("MSG_ID_INVALID")])
            let receipt = try value(_internal_requestBotPaymentReceipt(account: account, messageId: message))
            XCTAssertEqual(receipt.date, 200)
            XCTAssertEqual(receipt.botPaymentId, PeerId(71))
            XCTAssertEqual(receipt.info, details)
            XCTAssertEqual(receipt.shippingOption?.id, "mail")
            XCTAssertEqual(receipt.shippingOption?.prices.map(\.amount), [200, -30])
            XCTAssertEqual(receipt.tipAmount, 25)
            XCTAssertEqual(receipt.credentialsTitle, "Visa 1234")
            XCTAssertEqual(receipt.invoiceMedia.title, "Book")
            XCTAssertEqual(receipt.invoiceMedia.totalAmount, 1296)
            XCTAssertEqual(receipt.invoiceMedia.subscriptionPeriod, 3600)
            XCTAssertNil(receipt.transactionId)
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeer(PeerId(71))?.id }), PeerId(71))
            let other = try value(_internal_requestBotPaymentReceipt(account: account, messageId: message))
            XCTAssertNotEqual(receipt, other)
            XCTAssertEqual(other.date, 201)
            XCTAssertNil(other.info)
            XCTAssertNil(other.shippingOption)
            XCTAssertNil(other.tipAmount)
            XCTAssertEqual(other.credentialsTitle, "")
            XCTAssertEqual(other.invoiceMedia.totalAmount, 71)
            XCTAssertEqual(other.invoiceMedia.currency, "XTR")
            XCTAssertEqual(other.transactionId, "transaction-4")
            XCTAssertEqual(try failure(_internal_requestBotPaymentReceipt(account: account, messageId: message)), "generic")
            let expected: [Data] = Array(repeating: wireWords(0x2478d1cc) + paymentPeer(41) + wireWords(19), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testClearSavedInformationMapsIndependentFlagsEvenForFalseReplies() throws {
        try withAccount { account, engine in
            let method = "payments.clearSavedInfo"
            engine.route(method) { _ in .value(wireWords(0xbc799737)) }
            let masks: [BotPaymentInfo] = [[], .paymentInfo, .shippingInfo, [.paymentInfo, .shippingInfo]]
            for info in masks {
                XCTAssertTrue(try terminal(_internal_clearBotPaymentInfo(network: account.network, info: info)))
            }
            let expected: [Data] = [0, 1, 2, 3].map { wireWords(0xd83d70c1, $0) }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testGiftSourcesKeepPeerAndMessageFlagsInTheirOwnWirePositions() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let method = "payments.getPaymentForm"
            engine.route(method) { _ in .value(paymentGiftForm) }
            let peer = PeerId(41)
            let reference = StarGiftReference.message(messageId: message)
            let bold = [MessageTextEntity(range: 0..<2, type: .Bold)]
            let option = CachedPremiumGiftOption(months: 3, currency: "XTR", amount: 600, botUrl: nil, storeProductId: nil)
            let sources: [BotPaymentInvoiceSource] = [
                .starGift(hideName: true, includeUpgrade: true, peerId: peer, giftId: 123, text: "Hi", entities: bold),
                .starGiftUpgrade(keepOriginalInfo: true, reference: reference),
                .starGiftTransfer(reference: reference, toPeerId: peer),
                .premiumGift(peerId: peer, option: option, text: "Hi", entities: bold),
                .starGiftResale(slug: "lot", toPeerId: peer, ton: true, hideName: false, text: "Hi", entities: bold),
                .starGiftPrepaidUpgrade(peerId: peer, hash: "prepaid"),
                .starGiftDropOriginalDetails(reference: reference),
                .starGiftAuctionBid(update: true, hideName: true, peerId: peer, giftId: 88, bidAmount: 900, text: "Hi", entities: bold),
                .starGiftAuctionBid(update: true, hideName: true, peerId: nil, giftId: 88, bidAmount: 901, text: "Hi", entities: bold)
            ]
            for source in sources {
                XCTAssertEqual(try value(form(account, source)).id, 53)
            }
            let note = wireWords(0x751f3146) + paymentText("Hi") + wireVector([wireWords(0xbd610bc9, 0, 2)])
            let target = paymentPeer(41)
            let user = wireWords(0xf21158c6) + wireLong(41) + wireLong(1041)
            let gift = wireWords(0x69279795, 19)
            let invoices: [Data] = [
                paymentBytes(wireWords(0xe8625e92, 7), target, wireLong(123), note),
                wireWords(0x4d818d5d, 1) + gift,
                wireWords(0x4a5f5bd9) + gift + target,
                paymentBytes(wireWords(0xdabab2ef, 1), user, wireWords(3), note),
                paymentBytes(wireWords(0xe9b0c658, 7), paymentText("lot"), target, note),
                wireWords(0x9a0b48b8) + target + paymentText("prepaid"),
                wireWords(0x0923d8d1) + gift,
                paymentBytes(wireWords(0x1ecafa10, 15), target, wireLong(88), wireLong(900), note),
                wireWords(0x1ecafa10, 4) + wireLong(88) + wireLong(901)
            ]
            let expected: [Data] = invoices.map { wireWords(0x37148dbb, 0) + $0 }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testTopUpsGiveawaysAndGiftCodesResolveOnlyStoredOptionalPeers() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42], in: account)
            let method = "payments.getPaymentForm"
            engine.route(method) { _ in .value(paymentStarsForm) }
            let peer = PeerId(41)
            let extras = [PeerId(99), PeerId(42)]
            let topUp = StarsTopUpOption(count: 80, storeProductId: nil, currency: "EUR", amount: 330, isExtended: false)
            let option = PremiumGiftCodeOption(users: 1, months: 6, storeProductId: "offer", storeQuantity: 2, currency: "USD", amount: 500)
            let sources: [BotPaymentInvoiceSource] = [
                .stars(option: topUp, peerId: peer),
                .stars(option: topUp, peerId: PeerId(99)),
                .starsGift(peerId: peer, count: 80, currency: "EUR", amount: 330),
                .starsGiveaway(stars: 80, boostPeer: peer, additionalPeerIds: extras, countries: ["FR"], onlyNewSubscribers: true,
                               showWinners: true, prizeDescription: "Box", randomId: 1234, untilDate: 9000, currency: "EUR", amount: 330, users: 2),
                .premiumGiveaway(boostPeer: peer, additionalPeerIds: extras, countries: ["FR"], onlyNewSubscribers: true,
                                 showWinners: true, prizeDescription: "Box", randomId: 1234, untilDate: 9000, currency: "EUR", amount: 330, option: option),
                .giftCode(users: [peer, PeerId(99)], currency: "EUR", amount: 330, option: option, text: "Hi",
                          entities: [MessageTextEntity(range: 0..<2, type: .Bold)])
            ]
            for source in sources {
                XCTAssertEqual(try value(form(account, source)).id, 52)
            }
            let amount = paymentText("EUR") + wireLong(330)
            let user = wireWords(0xf21158c6) + wireLong(41) + wireLong(1041)
            let optionData = paymentBytes(wireWords(0x257e962b, 3, 1, 6), paymentText("offer"), wireWords(2), paymentText("USD"), wireLong(500))
            let giveaway = paymentBytes(paymentPeer(41), wireVector([paymentPeer(42)]), wireVector([paymentText("FR")]),
                                        paymentText("Box"), wireLong(1234), wireWords(9000), amount)
            let note = wireWords(0x751f3146) + paymentText("Hi") + wireVector([wireWords(0xbd610bc9, 0, 2)])
            let invoices: [Data] = [
                paymentBytes(wireWords(0x65f00ce3, 0xf9a2a6cb, 1), wireLong(80), amount, paymentPeer(41)),
                wireWords(0x65f00ce3, 0xf9a2a6cb, 0) + wireLong(80) + amount,
                paymentBytes(wireWords(0x65f00ce3, 0x1d741ef7), user, wireLong(80), amount),
                paymentBytes(wireWords(0x65f00ce3, 0x751f08fa, 31), wireLong(80), giveaway, wireWords(2)),
                paymentBytes(wireWords(0x98986c0d, 0x160544ca, 31), giveaway, optionData),
                paymentBytes(wireWords(0x98986c0d, 0xfb790393, 2), wireVector([user]), amount, note, optionData)
            ]
            let expected: [Data] = invoices.map { wireWords(0x37148dbb, 0) + $0 }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testMissingMandatoryPeersFailBeforeFormInvoiceValidationCheckoutAndReceiptRPCs() throws {
        try withAccount { account, engine in
            let missing = PeerId(41)
            let option = PremiumGiftCodeOption(users: 1, months: 3, storeProductId: nil, storeQuantity: 0, currency: "EUR", amount: 100)
            let gift = CachedPremiumGiftOption(months: 3, currency: "EUR", amount: 100, botUrl: nil, storeProductId: nil)
            let sources: [BotPaymentInvoiceSource] = [
                .message(message),
                .premiumGiveaway(boostPeer: missing, additionalPeerIds: [], countries: [], onlyNewSubscribers: false,
                                 showWinners: false, prizeDescription: nil, randomId: 1, untilDate: 8100, currency: "EUR", amount: 100, option: option),
                .starsGift(peerId: missing, count: 1, currency: "EUR", amount: 100),
                .starsGiveaway(stars: 1, boostPeer: missing, additionalPeerIds: [], countries: [], onlyNewSubscribers: false,
                               showWinners: false, prizeDescription: nil, randomId: 2, untilDate: 8100, currency: "EUR", amount: 100, users: 1),
                .starGift(hideName: false, includeUpgrade: false, peerId: missing, giftId: 2, text: nil, entities: nil),
                .starGiftTransfer(reference: .message(messageId: message), toPeerId: missing),
                .premiumGift(peerId: missing, option: gift, text: nil, entities: nil),
                .starGiftResale(slug: "gift", toPeerId: missing, ton: false, hideName: true, text: nil, entities: nil),
                .starGiftPrepaidUpgrade(peerId: missing, hash: "no"),
                .starGiftAuctionBid(update: false, hideName: false, peerId: missing, giftId: 2, bidAmount: 3, text: nil, entities: nil)
            ]
            for source in sources {
                XCTAssertEqual(try failure(form(account, source)), "generic")
            }
            XCTAssertEqual(try failure(_internal_fetchBotPaymentInvoice(postbox: account.postbox, network: account.network, source: .message(message))), "generic")
            XCTAssertEqual(try failure(_internal_validateBotPaymentForm(account: account, saveInfo: true, source: .message(message), formInfo: empty)), "generic")
            XCTAssertEqual(try failure(send(account, .message(message), .applePay(data: "{}"))), "generic")
            XCTAssertEqual(try failure(_internal_requestBotPaymentReceipt(account: account, messageId: message)), "generic")
            for method in ["payments.getPaymentForm", "payments.validateRequestedInfo", "payments.sendPaymentForm", "payments.getPaymentReceipt"] {
                XCTAssertTrue(engine.payloads(method).isEmpty)
            }
        }
    }
}
