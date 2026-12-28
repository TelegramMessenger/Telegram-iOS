#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func onchainMessage(_ message: StarGiftOnchainOfferTransaction.Message) -> [Any] {
    return [message.destination, message.value, message.mode, Array(message.body), message.initState.map { [Array($0.code), Array($0.data)] } as Any]
}

private func onchainOffer(_ value: StarGiftOnchainOfferTransaction) -> [Any] {
    return [value.offerId, value.offerAddress, value.expiresAt, onchainMessage(value.message), value.gaslessMessage.map(onchainMessage) as Any, value.rentBudget as Any, value.executionAllowance as Any, value.forwardAmount as Any, value.fine as Any]
}

private func salePayload(_ value: StarGiftOnchainSalePayload) -> [Any] {
    switch value {
    case let .telemint(data):
        return ["telemint", data.nftAddress, data.amount, Array(data.payload), data.gaslessAvailable]
    case let .fixedSale(data):
        return ["fixed", data.saleAddress, data.messages.map(onchainMessage), data.gaslessMessages.map { $0.map(onchainMessage) } as Any]
    }
}

private func saleError(_ error: StarGiftOnchainSaleError) -> String {
    switch error {
    case .saleDisabled: return "saleDisabled"
    case .notForSale: return "notForSale"
    case .priceChanged: return "priceChanged"
    case .priceInvalid: return "priceInvalid"
    case .notMinted: return "notMinted"
    case .saleActive: return "saleActive"
    case .saleInactive: return "saleInactive"
    case .notOwner: return "notOwner"
    case .itemNotFound: return "itemNotFound"
    case .selfPurchase: return "selfPurchase"
    case .walletUnavailable: return "walletUnavailable"
    case .walletCreating: return "walletCreating"
    case .transactionCreationFailed: return "transactionCreationFailed"
    case .disallowedStarGift: return "disallowedStarGift"
    case .paidMessageRequired: return "paidMessageRequired"
    case let .serverProvided(text): return "serverProvided \(text)"
    case .generic: return "generic"
    }
}

private func onchainGift(_ bytes: [UInt8]) throws -> StarGift {
    guard let api = Api.parse(Buffer(data: Data(bytes))) as? Api.StarGift, let gift = StarGift(apiStarGift: api) else {
        throw CocoaError(.coderReadCorrupt)
    }
    return gift
}

func observeLinkedPayOnchain(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let coded = value as? [String: Any] { return .rpcError(Int32(coded["code"] as! Int), coded["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        try host.seedUsers([1000, 55], in: account)
        let telegram = TelegramEngine(account: account)
        func values<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any, _ failure: @escaping (E) -> String) throws -> [Any] {
            var values: [Any] = []
            let result = try host.first(signal
            |> map { value -> String? in
                values.append(describe(value))
                return nil
            }
            |> then(Signal<String?, E>.single("ok"))
            |> `catch` { error -> Signal<String?, NoError> in .single(failure(error)) }
            |> filter { $0 != nil })
            return values + [result!]
        }
        func tonError(_ error: TonApiRequestError) -> String {
            return "\(error.code) \(error.description)"
        }
        func messageId(_ peer: Any, _ id: Any) -> MessageId {
            return MessageId(peerId: PeerId(peer as! Int64), namespace: Namespaces.Message.Cloud, id: Int32(id as! Int))
        }
        func store(_ id: MessageId, incoming: Bool, forwarded: Bool = false, action: TelegramMediaActionType) throws {
            _ = try host.first(account.postbox.transaction { transaction -> Void in
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 500, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], forwardInfo: forwarded ? StoreMessageForwardInfo(authorId: id.peerId, sourceId: nil, sourceMessageId: nil, date: 77, authorSignature: "sig", psaType: nil, flags: []) : nil, authorId: incoming ? id.peerId : account.peerId, text: "note", attributes: [], media: [TelegramMediaAction(action: action)])
                _ = transaction.addMessages([message], location: .Random)
            })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "sale":
                let spec = a[2] as! [Any]
                let buyerPeer = { (value: Any) -> PeerId? in (value as? Int64).map { PeerId($0) } }
                let action: StarGiftOnchainSaleAction
                switch spec[0] as! String {
                case "buy": action = .buy(expectedAmount: spec[1] as! Int64, peerId: buyerPeer(spec[2]), hideName: spec[3] as! Bool, text: spec[4] as? String, entities: (spec[4] as? String).map { [MessageTextEntity(range: 0 ..< $0.utf16.count, type: .Bold)] })
                case "buyStars": action = .buyStarsListing(expectedAmount: spec[1] as! Int64, peerId: buyerPeer(spec[2]), hideName: spec[3] as! Bool, text: spec[4] as? String)
                case "list": action = .list(amount: spec[1] as! Int64)
                case "change": action = .changePrice(amount: spec[1] as! Int64)
                default: action = .cancel
                }
                results.append(try values(telegram.payments.requestStarGiftOnchainSalePayload(slug: a[1] as! String, action: action), salePayload, saleError))
            case "offer":
                results.append(try values(telegram.payments.sendStarGiftOnchainOffer(slug: a[1] as! String, amount: a[2] as! Int64, duration: Int32(a[3] as! Int), randomId: a[4] as! Int64), onchainOffer, tonError))
            case "acceptOffer":
                results.append(try values(telegram.payments.acceptStarGiftOnchainOffer(offerMessageId: Int32(a[1] as! Int)), onchainOffer, tonError))
            case "declineOffer":
                results.append(try values(telegram.payments.declineStarGiftOnchainOffer(offerMessageId: Int32(a[1] as! Int)), { _ -> Any in NSNull() }, tonError))
            case "cancelOffer":
                results.append(try values(telegram.payments.cancelStarGiftOnchainOffer(offerMessageId: Int32(a[1] as! Int)), onchainOffer, tonError))
            case "resolve":
                results.append(try values(telegram.payments.resolveStarGiftOffer(messageId: messageId(55 as Int64, a[1]), accept: a[2] as! Bool), { _ -> Any in NSNull() }, { _ in "generic" }))
            case "sendOffer":
                let price = CurrencyAmount(amount: StarsAmount(value: a[3] as! Int64, nanos: 0), currency: a[4] as! String == "ton" ? .ton : .stars)
                results.append(try values(telegram.payments.sendStarGiftOffer(peerId: PeerId(a[1] as! Int64), slug: a[2] as! String, amount: price, duration: Int32(a[5] as! Int), allowPaidStars: a[6] as? Int64), { _ -> Any in NSNull() }, { _ in "generic" }))
            case "storeOffer":
                let offer = StarGiftOnchainOffer(flags: StarGiftOnchainOffer.Flags(rawValue: Int32(a[3] as! Int)), offerId: a[4] as! Int64, gift: try onchainGift(a[5] as! [UInt8]), amount: 11, feeBps: 12, expiresAt: 13, offerAddress: "addr", buyerRefund: 14, fine: nil)
                try store(messageId(a[1], a[2]), incoming: true, forwarded: a[6] as! Bool, action: .starGiftOnchainOffer(offer))
            case "storeGift":
                let currency: CurrencyAmount.Currency = a[4] as! String == "ton" ? .ton : .stars
                let flags = a[5] as! [Bool]
                try store(messageId(a[1], a[2]), incoming: a[3] as! Bool, action: .starGiftUnique(gift: try onchainGift(a[6] as! [UInt8]), isUpgrade: false, isTransferred: false, savedToProfile: flags[2], canExportDate: nil, transferStars: nil, isRefunded: flags[3], isPrepaidUpgrade: false, peerId: nil, senderId: nil, savedId: nil, resaleAmount: CurrencyAmount(amount: StarsAmount(value: 5, nanos: 0), currency: currency), canTransferDate: nil, canResaleDate: nil, dropOriginalDetailsStars: nil, assigned: flags[0], fromOffer: flags[1], canCraftAt: nil, isCrafted: false, text: nil, entities: nil, nameHidden: false))
            case "mark":
                results.append(try values(telegram.payments.markStarGiftOnchainOfferLocally(messageId: messageId(a[1], a[2]), offerId: a[3] as? Int64, flags: StarGiftOnchainOffer.Flags(rawValue: Int32(a[4] as! Int))), { _ -> Any in NSNull() }, { _ in "never" }))
            case "localFlags":
                let timestamp: Int32 = a[3] as! String == "later" ? Int32.max : 0
                results.append(starGiftOnchainOfferFlagsWithLocalOutcome(offerId: a[1] as! Int64, serverFlags: StarGiftOnchainOffer.Flags(rawValue: Int32(a[2] as! Int)), timestamp: timestamp).rawValue)
            case "message":
                let id = messageId(a[1], a[2])
                results.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let message = transaction.getMessage(id), let action = message.media.first as? TelegramMediaAction else {
                        return NSNull()
                    }
                    switch action.action {
                    case let .starGiftOnchainOffer(offer):
                        return [message.text, offer.flags.rawValue, offer.offerId, offer.amount, offer.buyerRefund as Any, message.forwardInfo.map { [$0.date, $0.authorSignature as Any] as [Any] } as Any] as [Any]
                    case let .starGiftUnique(_, _, _, savedToProfile, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                        return [message.text, savedToProfile] as [Any]
                    default:
                        return NSNull()
                    }
                }))
            case "acceptGift":
                results.append(try values(telegram.payments.acceptOnchainStarGift(messageId: messageId(a[1], a[2])), { $0 }, { _ in "never" }))
            case "acceptChannelGift":
                let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(9)), namespace: Namespaces.Message.Cloud, id: 1)
                results.append(try values(telegram.payments.acceptOnchainStarGift(messageId: id), { $0 }, { _ in "never" }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["results": results, "requests": requests]
}
#endif
