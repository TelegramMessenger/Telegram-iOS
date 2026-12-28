#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerIds(_ value: Any?) -> [PeerId] {
    (value as! [NSNumber]).map { PeerId($0.int64Value) }
}

private func source(_ spec: Fields) -> BotPaymentInvoiceSource {
    switch spec["kind"] as! String {
    case "slug":
        return .slug(spec["value"] as! String)
    case "subscription":
        return .starsChatSubscription(hash: spec["value"] as! String)
    case "starsGift":
        return .starsGift(peerId: PeerId(number(spec["peer"])), count: number(spec["count"]), currency: "XTR", amount: number(spec["amount"]))
    case "premiumGiveaway":
        let option = spec["option"] as! Fields
        return .premiumGiveaway(boostPeer: PeerId(number(spec["boost"])), additionalPeerIds: peerIds(spec["additional"]),
            countries: spec["countries"] as! [String], onlyNewSubscribers: spec["newOnly"] as! Bool, showWinners: spec["winners"] as! Bool,
            prizeDescription: spec["prize"] as? String, randomId: number(spec["random"]), untilDate: Int32(number(spec["until"])),
            currency: "USD", amount: number(spec["amount"]), option: PremiumGiftCodeOption(users: Int32(number(option["users"])),
                months: Int32(number(option["months"])), storeProductId: option["product"] as? String,
                storeQuantity: Int32(number(option["quantity"])), currency: "USD", amount: number(option["amount"])))
    case "starsGiveaway":
        return .starsGiveaway(stars: number(spec["stars"]), boostPeer: PeerId(number(spec["boost"])), additionalPeerIds: peerIds(spec["additional"]),
            countries: spec["countries"] as! [String], onlyNewSubscribers: spec["newOnly"] as! Bool, showWinners: spec["winners"] as! Bool,
            prizeDescription: spec["prize"] as? String, randomId: number(spec["random"]), untilDate: Int32(number(spec["until"])),
            currency: "USD", amount: number(spec["amount"]), users: Int32(number(spec["users"])))
    default:
        preconditionFailure()
    }
}

private func describe(_ gift: ProfileGiftsContext.State.StarGift) -> Fields {
    var value: Fields = ["date": gift.date, "saved": gift.savedToProfile, "nameHidden": gift.nameHidden,
                         "transferStars": optional(gift.transferStars), "text": optional(gift.text), "refunded": gift.isRefunded]
    if case let .unique(unique) = gift.gift {
        value["gift"] = [unique.id, unique.giftId, unique.number, unique.slug] as [Any]
    }
    switch gift.reference {
    case let .message(messageId):
        value["reference"] = ["message", messageId.peerId.toInt64(), messageId.id] as [Any]
    case let .peer(peerId, id):
        value["reference"] = ["peer", peerId.toInt64(), id] as [Any]
    default:
        value["reference"] = NSNull()
    }
    return value
}

private func describe(_ result: SendBotPaymentResult) -> [Any] {
    switch result {
    case let .externalVerificationRequired(url):
        return ["verification", url]
    case let .done(receiptMessageId, subscriptionPeerId, uniqueStarGift):
        return ["done", optional(receiptMessageId.map { [$0.peerId.toInt64(), Int64($0.id)] }), optional(subscriptionPeerId?.toInt64()),
                optional(uniqueStarGift.map { describe($0) })]
    }
}

func observeLinkedStarsPayments(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        let payments = TelegramEngine(account: account).payments
        try host.seedUsers((input["users"] as! [NSNumber]).map(\.int64Value), in: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String {
                    return .error(error)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        func result<E>(_ signal: Signal<SendBotPaymentResult, E>) throws -> [Any] {
            try host.first(signal |> map { describe($0) } |> `catch` { error -> Signal<[Any], NoError> in
                .single(["error", String(describing: error)])
            })
        }
        func failure<T, E>(_ signal: Signal<T, E>) throws -> String {
            try host.first(signal |> map { _ in "value" } |> `catch` { error -> Signal<String, NoError> in
                .single(String(describing: error))
            })
        }
        for action in input["actions"] as! [Fields] {
            switch action["op"] as! String {
            case "stars":
                trace.append(try result(payments.sendStarsPaymentForm(formId: number(action["form"]), source: source(action["source"] as! Fields))))
            case "bot":
                let credentials: BotPaymentCredentials
                if let data = action["apple"] as? String {
                    credentials = .applePay(data: data)
                } else if let id = action["saved"] as? String {
                    credentials = .saved(id: id, tempPassword: Data((action["password"] as! String).utf8))
                } else {
                    credentials = .generic(data: action["data"] as! String, saveOnServer: action["save"] as! Bool)
                }
                trace.append(try result(payments.sendBotPaymentForm(source: source(action["source"] as! Fields), formId: number(action["form"]),
                    validatedInfoId: action["info"] as? String, shippingOptionId: action["shipping"] as? String,
                    tipAmount: (action["tip"] as? NSNumber)?.int64Value, credentials: credentials)))
            case "invoice":
                trace.append(try failure(payments.fetchBotPaymentInvoice(source: source(action["source"] as! Fields))))
            case "form":
                trace.append(try failure(payments.fetchBotPaymentForm(source: source(action["source"] as! Fields), themeParams: nil)))
            case "validate":
                trace.append(try failure(payments.validateBotPaymentForm(saveInfo: action["save"] as! Bool,
                    source: source(action["source"] as! Fields),
                    formInfo: BotPaymentRequestedInfo(name: action["name"] as? String, phone: nil, email: nil, shippingAddress: nil))))
            case "receipt":
                trace.append(try failure(payments.requestBotPaymentReceipt(messageId: MessageId(peerId: PeerId(number(action["peer"])),
                    namespace: Namespaces.Message.Cloud, id: Int32(number(action["id"]))))))
            case "clear":
                let ended = try host.terminal(payments.clearBotPaymentInfo(info: BotPaymentInfo(rawValue: Int32(number(action["info"])))))
                trace.append(ended ? "cleared" : "failed")
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
