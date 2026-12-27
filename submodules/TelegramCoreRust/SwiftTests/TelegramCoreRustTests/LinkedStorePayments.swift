#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias StoreFields = [String: Any]

private func linkedStorePurpose(_ a: StoreFields, ids: [Int64: PeerId]) throws -> AppStoreTransactionPurpose {
    func peer(_ id: Int64) -> PeerId { ids[id] ?? PeerId(id) }
    func currency() -> String { a["currency"] as! String }
    func amount() -> Int64 { a["amount"] as! Int64 }
    switch a["kind"] as! String {
    case "subscription": return .subscription
    case "upgrade": return .upgrade
    case "restore": return .restore
    case "gift": return .gift(peerId: peer(a["peer"] as! Int64), currency: currency(), amount: amount())
    case "stars":
        return .stars(count: a["count"] as! Int64, currency: currency(), amount: amount(), peerId: (a["peer"] as? Int64).map(peer))
    case "starsGift":
        return .starsGift(peerId: peer(a["peer"] as! Int64), count: a["count"] as! Int64, currency: currency(), amount: amount())
    case "authCode":
        return .authCode(restore: a["restore"] as! Bool, phoneNumber: a["phone"] as! String, phoneCodeHash: a["hash"] as! String,
            premiumDays: a["days"] as! Int32, currency: currency(), amount: amount())
    case "giftCode":
        let entities = (a["bold"] as? [[Int]]).map { ranges in
            ranges.map { MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold) }
        }
        return .giftCode(peerIds: (a["users"] as! [Int64]).map(peer), boostPeer: (a["boost"] as? Int64).map(peer),
            currency: currency(), amount: amount(), text: a["text"] as? String, entities: entities)
    case "giveaway", "starsGiveaway":
        let boost = peer(a["boost"] as! Int64)
        let extra = (a["additional"] as! [Int64]).map(peer)
        let countries = a["countries"] as! [String]
        let onlyNew = a["new"] as! Bool
        let winners = a["winners"] as! Bool
        let prize = a["prize"] as? String
        let randomId = a["random"] as! Int64
        let until = a["until"] as! Int32
        if a["kind"] as? String == "starsGiveaway" {
            return .starsGiveaway(stars: a["stars"] as! Int64, boostPeer: boost, additionalPeerIds: extra, countries: countries,
                onlyNewSubscribers: onlyNew, showWinners: winners, prizeDescription: prize, randomId: randomId, untilDate: until,
                currency: currency(), amount: amount(), users: a["users"] as! Int32)
        }
        return .giveaway(boostPeer: boost, additionalPeerIds: extra, countries: countries, onlyNewSubscribers: onlyNew,
            showWinners: winners, prizeDescription: prize, randomId: randomId, untilDate: until, currency: currency(), amount: amount())
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedPaymentPeer(_ row: StoreFields, host: OfflineAccountCase) throws -> Peer {
    let id = row["id"] as! Int64
    switch row["type"] as! String {
    case "user": return host.fixtureUser(id)
    case "noHash":
        return TelegramUser(id: PeerId(id), accessHash: nil, firstName: row["name"] as? String, lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: row["name"] as! String,
            photo: [], participantCount: row["members"] as! Int, role: .member, membership: .Member, flags: [], defaultBannedRights: nil,
            migrationReference: nil, creationDate: row["date"] as! Int32, version: row["version"] as! Int)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStorePayments(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func collect<T, E>(_ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
        let values = signal |> map { [encode($0)] } |> reduceLeft(value: [Any](), f: +)
        switch try host.first(dematerialize(signal: values)) {
        case let .Next(items): return items
        case let .Error(error): return String(describing: error)
        case .Completion: return "completed"
        }
    }
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let rpc = value as? StoreFields { return .rpcError(rpc["code"] as! Int32, rpc["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let rows = input["peers"] as! [StoreFields]
        let peers = try rows.map { try linkedPaymentPeer($0, host: host) }
        let ids = Dictionary(uniqueKeysWithValues: zip(rows, peers).map { ($0.0["id"] as! Int64, $0.1.id) })
        if !peers.isEmpty {
            _ = try host.first(account.postbox.transaction { tx in
                updatePeersCustom(transaction: tx, peers: peers, update: { _, new in new })
            })
        }
        let payments = TelegramEngine(account: account).payments
        var manager: UnauthorizedAccountStateManager?
        let notifications = ValuePromise<[String]>([])
        let history = Atomic<[String]>(value: [])
        func record(_ value: String) { notifications.set(history.modify { $0 + [value] }) }
        for a in input["actions"] as! [StoreFields] {
            func provider() -> String { a["provider"] as! String }
            func crypto() -> String { a["crypto"] as! String }
            switch a["op"] as! String {
            case "providers":
                trace.append(try collect(payments.getOnrampProviders(cryptoCurrency: a["crypto"] as? String)) { providers in
                    providers.map { [$0.id, $0.name, $0.cryptoCurrencies, $0.supportsBaseCurrencies, $0.supportsLimits, $0.supportsQuote] as [Any] }
                })
            case "currencies":
                trace.append(try collect(payments.getOnrampBaseCurrencies(provider: provider(), cryptoCurrency: crypto())) { $0 })
            case "availability":
                let signal = payments.getOnrampAvailability(provider: provider(), cryptoCurrency: crypto(), baseCurrency: a["base"] as? String)
                trace.append(try collect(signal) { value in
                    let methods = value.methods.map { [$0.paymentMethod, $0.isAvailable] as [Any] }
                    return [value.isAllowed, value.isBuyAllowed, value.countryCode, value.state as Any, methods] as [Any]
                })
            case "limits":
                let signal = payments.getOnrampLimits(provider: provider(), cryptoCurrency: crypto(), baseCurrency: a["base"] as! String, paymentMethod: a["method"] as? String)
                trace.append(try collect(signal) { [$0.baseCurrency, $0.baseMinAmount, $0.baseMaxAmount, $0.cryptoMinAmount, $0.cryptoMaxAmount, $0.paymentMethod] })
            case "quote":
                let amount: OnrampQuoteAmount
                if let base = a["baseAmount"] as? String { amount = .base(base) }
                else { amount = .crypto(a["cryptoAmount"] as! String) }
                let signal = payments.getOnrampQuote(provider: provider(), cryptoCurrency: crypto(), baseCurrency: a["base"] as! String, amount: amount, paymentMethod: a["method"] as? String)
                trace.append(try collect(signal) { q in
                    [q.baseCurrency, q.baseAmount, q.cryptoCurrency, q.cryptoAmount, q.cryptoPrice, q.feeAmount, q.extraFeeAmount,
                        q.networkFeeAmount, q.totalAmount, q.paymentMethod, q.expiresDate] as [Any]
                })
            case "session":
                let signal = payments.createOnrampSession(provider: provider(), cryptoCurrency: crypto(), address: a["address"] as! String,
                    paymentMethod: a["method"] as? String, baseCurrency: a["base"] as? String, baseAmount: a["baseAmount"] as? String,
                    memo: a["memo"] as? String, theme: a["theme"] as? String, successReturnUrl: a["success"] as? String, failReturnUrl: a["failure"] as? String)
                trace.append(try collect(signal) { [$0.provider, $0.sessionId, $0.url, $0.expiresDate] as [Any] })
            case "eligible":
                trace.append(try collect(payments.canPurchasePremium(purpose: linkedStorePurpose(a, ids: ids))) { $0 })
            case "unauthorized":
                manager = UnauthorizedAccountStateManager(network: account.network, updateLoginToken: { record("login-token") },
                    updateSentCode: { _ in record("sent-code") }, displayServiceNotification: { record($0) })
                manager?.reset()
            case "notifications":
                let count = a["count"] as! Int
                trace.append(try host.first(notifications.get() |> filter { $0.count >= count }))
            case "receipt":
                let purpose = try linkedStorePurpose(a, ids: ids)
                let data = Data(a["bytes"] as! [UInt8])
                let signal: Signal<Never, AssignAppStoreTransactionError>
                if let manager {
                    signal = _internal_sendAppStoreReceipt(postbox: account.postbox, network: account.network, stateManager: manager, receipt: data, purpose: purpose)
                } else {
                    signal = payments.sendAppStoreReceipt(receipt: data, purpose: purpose)
                }
                let failure = Atomic<String?>(value: nil)
                let completed = try host.terminal(signal |> mapError { error -> AssignAppStoreTransactionError in
                    _ = failure.swap(String(describing: error))
                    return error
                })
                trace.append([completed, failure.with { $0 } as Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as StoreFields
}
#endif
