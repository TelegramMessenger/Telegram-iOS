#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PaymentFields = [String: Any]

private func paymentMessageId(_ fields: PaymentFields) -> MessageId {
    MessageId(peerId: PeerId(fields["peer"] as! Int64), namespace: fields["namespace"] as! Int32, id: fields["id"] as! Int32)
}

private func paymentSource(_ fields: PaymentFields) throws -> BotPaymentInvoiceSource {
    let peer = (fields["peer"] as? Int64).map { PeerId($0) }
    let text = fields["text"] as? String
    let entities = (fields["bold"] as? [[Int]]).map { ranges in
        ranges.map { MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold) }
    }
    func reference() -> StarGiftReference {
        .message(messageId: paymentMessageId(fields["reference"] as! PaymentFields))
    }
    func option<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: fields["option"]!))
    }
    func peers() -> [PeerId] { (fields["peers"] as! [Int64]).map { PeerId($0) } }
    switch fields["kind"] as! String {
    case "slug": return .slug(fields["slug"] as! String)
    case "message": return .message(paymentMessageId(fields))
    case "subscription": return .starsChatSubscription(hash: fields["hash"] as! String)
    case "gift":
        return .starGift(hideName: fields["hide"] as! Bool, includeUpgrade: fields["upgrade"] as! Bool, peerId: peer!,
            giftId: fields["gift"] as! Int64, text: text, entities: entities)
    case "upgrade": return .starGiftUpgrade(keepOriginalInfo: fields["keep"] as! Bool, reference: reference())
    case "transfer": return .starGiftTransfer(reference: reference(), toPeerId: peer!)
    case "premium":
        let gift = CachedPremiumGiftOption(months: fields["months"] as! Int32, currency: fields["currency"] as! String,
            amount: fields["amount"] as! Int64, botUrl: fields["botUrl"] as? String, storeProductId: fields["product"] as? String)
        return .premiumGift(peerId: peer!, option: gift, text: text, entities: entities)
    case "resale":
        return .starGiftResale(slug: fields["slug"] as! String, toPeerId: peer!, ton: fields["ton"] as! Bool,
            hideName: fields["hide"] as! Bool, text: text, entities: entities)
    case "prepaid": return .starGiftPrepaidUpgrade(peerId: peer!, hash: fields["hash"] as! String)
    case "drop": return .starGiftDropOriginalDetails(reference: reference())
    case "bid":
        return .starGiftAuctionBid(update: fields["update"] as! Bool, hideName: fields["hide"] as! Bool, peerId: peer,
            giftId: fields["gift"] as! Int64, bidAmount: fields["bid"] as! Int64, text: text, entities: entities)
    case "stars": return .stars(option: try option(StarsTopUpOption.self), peerId: peer)
    case "starsGift":
        return .starsGift(peerId: peer!, count: fields["count"] as! Int64, currency: fields["currency"] as! String, amount: fields["amount"] as! Int64)
    case "code":
        return .giftCode(users: peers(), currency: fields["currency"] as! String, amount: fields["amount"] as! Int64,
            option: try option(PremiumGiftCodeOption.self), text: text, entities: entities)
    case "starsGiveaway":
        return .starsGiveaway(stars: fields["count"] as! Int64, boostPeer: peer!, additionalPeerIds: peers(),
            countries: fields["countries"] as! [String], onlyNewSubscribers: fields["new"] as! Bool, showWinners: fields["show"] as! Bool,
            prizeDescription: fields["prize"] as? String, randomId: fields["random"] as! Int64, untilDate: fields["until"] as! Int32,
            currency: fields["currency"] as! String, amount: fields["amount"] as! Int64, users: fields["users"] as! Int32)
    case "premiumGiveaway":
        return .premiumGiveaway(boostPeer: peer!, additionalPeerIds: peers(), countries: fields["countries"] as! [String],
            onlyNewSubscribers: fields["new"] as! Bool, showWinners: fields["show"] as! Bool, prizeDescription: fields["prize"] as? String,
            randomId: fields["random"] as! Int64, untilDate: fields["until"] as! Int32, currency: fields["currency"] as! String,
            amount: fields["amount"] as! Int64, option: try option(PremiumGiftCodeOption.self))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func paymentCredentials(_ fields: PaymentFields) throws -> BotPaymentCredentials {
    switch fields["kind"] as! String {
    case "generic": return .generic(data: fields["data"] as! String, saveOnServer: fields["save"] as! Bool)
    case "apple": return .applePay(data: fields["data"] as! String)
    case "saved": return .saved(id: fields["id"] as! String, tempPassword: Data(fields["password"] as! [UInt8]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func paymentRequested(_ fields: PaymentFields) -> BotPaymentRequestedInfo {
    let address = (fields["address"] as? [String]).map {
        BotPaymentShippingAddress(streetLine1: $0[0], streetLine2: $0[1], city: $0[2], state: $0[3], countryIso2: $0[4], postCode: $0[5])
    }
    return BotPaymentRequestedInfo(name: fields["name"] as? String, phone: fields["phone"] as? String,
        email: fields["email"] as? String, shippingAddress: address)
}

private func paymentInfoRow(_ info: BotPaymentRequestedInfo) -> PaymentFields {
    let address = info.shippingAddress.map { [$0.streetLine1, $0.streetLine2, $0.city, $0.state, $0.countryIso2, $0.postCode] }
    return ["name": info.name as Any, "phone": info.phone as Any, "email": info.email as Any, "address": address as Any]
}

private func paymentPrices(_ prices: [BotPaymentPrice]) -> [[Any]] {
    prices.map { [$0.label, $0.amount] as [Any] }
}

private func paymentShippingRow(_ item: BotPaymentShippingOption) -> [Any] {
    [item.id, item.title, paymentPrices(item.prices)]
}

private func paymentInvoiceRow(_ item: BotPaymentInvoice) -> [Any] {
    [item.isTest, item.requestedFields.rawValue, item.currency, paymentPrices(item.prices), item.tip?.max as Any,
     item.tip?.suggested as Any, item.termsInfo?.termsUrl as Any, item.termsInfo?.isRecurrent as Any, item.subscriptionPeriod as Any]
}

private func paymentFormRow(_ form: BotPaymentForm) -> Any {
    let cards = form.savedCredentials.map { credential -> [String] in
        switch credential {
        case let .card(id, title): return [id, title]
        }
    }
    return [form.id, form.canSaveCredentials, form.passwordMissing, form.paymentBotId?.toInt64() as Any,
        form.providerId?.toInt64() as Any, form.url as Any, form.nativeProvider?.name as Any, form.nativeProvider?.params as Any,
        form.savedInfo.map(paymentInfoRow) as Any, cards, form.additionalPaymentMethods.map { [$0.title, $0.url] },
        paymentInvoiceRow(form.invoice)] as [Any]
}

private func paymentMessageRow(_ id: MessageId) -> [Any] { [id.peerId.toInt64(), id.namespace, id.id] }

private func paymentMediaRow(_ media: TelegramMediaInvoice) -> [Any] {
    [media.title, media.description, media.currency, media.totalAmount, media.flags.rawValue,
     media.subscriptionPeriod as Any, media.receiptMessageId.map(paymentMessageRow) as Any]
}

func observeLinkedPayments(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PaymentFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, script) in replies {
            engine.enqueue(method, script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func observe<T, E>(_ signal: Signal<T, E>, _ row: @escaping (T) -> Any) throws -> Any {
            try host.first(signal |> map(row) |> `catch` { error -> Signal<Any, NoError> in
                .single(["error": String(describing: error)])
            })
        }
        var trace: [Any] = []
        for action in input["actions"] as! [PaymentFields] {
            func source() throws -> BotPaymentInvoiceSource { try paymentSource(action["source"] as! PaymentFields) }
            switch action["op"] as! String {
            case "peer":
                let id = PeerId(action["id"] as! Int64)
                trace.append(try host.first(account.postbox.transaction { $0.getPeer(id)?.id.toInt64() }) as Any)
            case "form":
                trace.append(try observe(_internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox,
                    network: account.network, source: source(), themeParams: action["theme"] as? PaymentFields), paymentFormRow))
            case "preview":
                trace.append(try observe(_internal_fetchBotPaymentInvoice(postbox: account.postbox, network: account.network, source: source())) {
                    paymentMediaRow($0)
                })
            case "validate":
                trace.append(try observe(_internal_validateBotPaymentForm(account: account, saveInfo: action["save"] as! Bool,
                    source: source(), formInfo: paymentRequested(action["info"] as! PaymentFields))) {
                    [$0.id as Any, $0.shippingOptions?.map(paymentShippingRow) as Any] as [Any]
                })
            case "send":
                trace.append(try observe(_internal_sendBotPaymentForm(account: account, formId: action["form"] as! Int64, source: source(),
                    validatedInfoId: action["info"] as? String, shippingOptionId: action["shipping"] as? String,
                    tipAmount: action["tip"] as? Int64, credentials: paymentCredentials(action["credentials"] as! PaymentFields))) { value in
                    switch value {
                    case let .externalVerificationRequired(url): return ["verify", url]
                    case let .done(receipt, subscription, gift):
                        return ["done", receipt.map(paymentMessageRow) as Any, subscription?.toInt64() as Any, gift != nil] as [Any]
                    }
                })
            case "receipt":
                trace.append(try observe(_internal_requestBotPaymentReceipt(account: account, messageId: paymentMessageId(action))) {
                    [$0.date, $0.botPaymentId.toInt64(), $0.info.map(paymentInfoRow) as Any, $0.shippingOption.map(paymentShippingRow) as Any,
                     $0.tipAmount as Any, $0.credentialsTitle, paymentMediaRow($0.invoiceMedia), $0.transactionId as Any, paymentInvoiceRow($0.invoice)] as [Any]
                })
            case "clear":
                trace.append(try host.terminal(_internal_clearBotPaymentInfo(network: account.network, info: BotPaymentInfo(rawValue: action["mask"] as! Int32))))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: replies.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
