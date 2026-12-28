#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func codeOption(_ option: PremiumGiftCodeOption) -> [Any] {
    return [option.users, option.months, option.storeProductId as Any, option.storeQuantity, option.currency, option.amount]
}

private func codeOptions(_ options: [PremiumGiftCodeOption]) -> Any {
    return options.map(codeOption)
}

private func peerNumber(_ id: PeerId?) -> Any {
    guard let id else {
        return NSNull()
    }
    return [id.namespace._internalGetInt32Value(), id.id._internalGetInt64Value()] as [Any]
}

private func giveawayInfo(_ info: PremiumGiveawayInfo?) -> Any {
    guard let info else {
        return NSNull()
    }
    switch info {
    case let .ongoing(startDate, status):
        let described: Any
        switch status {
        case .notQualified: described = "notQualified"
        case .participating: described = "participating"
        case .almostOver: described = "almostOver"
        case let .notAllowed(reason):
            switch reason {
            case let .joinedTooEarly(date): described = ["joinedTooEarly", date] as [Any]
            case let .channelAdmin(peerId): described = ["channelAdmin", peerNumber(peerId)] as [Any]
            case let .disallowedCountry(country): described = ["disallowedCountry", country]
            }
        }
        return ["ongoing", startDate, described] as [Any]
    case let .finished(status, startDate, finishDate, winnersCount, activatedCount):
        let described: Any
        switch status {
        case .notWon: described = "notWon"
        case .refunded: described = "refunded"
        case let .wonPremium(slug): described = ["wonPremium", slug]
        case let .wonStars(stars): described = ["wonStars", stars] as [Any]
        }
        return ["finished", described, startDate, finishDate, winnersCount, activatedCount as Any] as [Any]
    }
}

func observeLinkedPayCodes(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        try host.seedUsers([1000, 55], in: account)
        let telegram = TelegramEngine(account: account)
        func collect<T>(_ signal: Signal<T, NoError>, _ describe: @escaping (T) -> Any) throws -> [Any] {
            var values: [Any] = []
            _ = try host.first(signal
            |> map { value -> Bool in
                values.append(describe(value))
                return false
            }
            |> then(.single(true))
            |> filter { $0 })
            return values
        }
        func finished<E>(_ signal: Signal<Never, E>, _ describe: @escaping (E) -> String) throws -> String {
            return try host.first(signal
            |> map { _ -> String in }
            |> then(Signal<String, E>.single("ok"))
            |> `catch` { error -> Signal<String, NoError> in
                .single(describe(error))
            })
        }
        for a in input["actions"] as! [[Any]] {
            let user = { (value: Any) -> PeerId? in (value as? Int64).map { PeerId($0) } }
            let peer = { (value: Any) -> PeerId in
                if let secret = value as? String, secret == "secret" {
                    return PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7))
                }
                return PeerId(value as! Int64)
            }
            switch a[0] as! String {
            case "seedSecret":
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [TelegramSecretChat(id: peer("secret"), creationDate: 1, regularPeerId: PeerId(55), accessHash: 2, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)], update: { _, updated in updated })
                })
            case "options":
                let peerId: PeerId? = a[1] is NSNull ? nil : peer(a[1])
                results.append(try collect(telegram.payments.premiumGiftCodeOptions(peerId: peerId, onlyCached: a[2] as! Bool), codeOptions))
            case "freshOptions":
                let peerId: PeerId? = a[1] is NSNull ? nil : peer(a[1])
                let signal: Signal<[PremiumGiftCodeOption], NoError> = _internal_premiumGiftCodeOptions(account: account, peerId: peerId)
                results.append(try collect(signal, codeOptions))
            case "decode":
                let option = try JSONDecoder().decode(PremiumGiftCodeOption.self, from: Data((a[1] as! String).utf8))
                results.append(codeOption(option))
            case "check":
                results.append(try collect(telegram.payments.checkPremiumGiftCode(slug: a[1] as! String)) { info -> Any in
                    guard let info else {
                        return NSNull()
                    }
                    return [info.slug, peerNumber(info.fromPeerId), info.messageId.map { [peerNumber($0.peerId), $0.namespace, $0.id] as [Any] } as Any, peerNumber(info.toPeerId), info.date, info.months, info.usedDate as Any, info.isGiveaway, info.isUsed] as [Any]
                })
            case "name":
                results.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let peer = transaction.getPeer(PeerId(a[1] as! Int64)) as? TelegramUser else {
                        return NSNull()
                    }
                    return peer.firstName as Any
                }))
            case "apply":
                results.append(try finished(telegram.payments.applyPremiumGiftCode(slug: a[1] as! String)) { error in
                    switch error {
                    case .generic: return "generic"
                    case let .waitForExpiration(value): return "wait \(value)"
                    }
                })
            case "info":
                results.append(try collect(telegram.payments.premiumGiveawayInfo(peerId: peer(a[1]), messageId: MessageId(peerId: peer(a[1]), namespace: Namespaces.Message.Cloud, id: Int32(a[2] as! Int))), giveawayInfo))
            case "launch":
                let purpose: LaunchGiveawayPurpose = a[2] is NSNull ? .premium : .stars(stars: a[2] as! Int64, users: Int32(a[3] as! Int))
                results.append(try finished(telegram.payments.launchPrepaidGiveaway(peerId: peer(a[1]), id: a[4] as! Int64, purpose: purpose, additionalPeerIds: (a[5] as! [Any]).compactMap(user), countries: a[6] as! [String], onlyNewSubscribers: a[7] as! Bool, showWinners: a[8] as! Bool, prizeDescription: a[9] as? String, randomId: a[10] as! Int64, untilDate: Int32(a[11] as! Int))) { _ in
                    "generic"
                })
            case "webDocumentsHost":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.remoteStorageConfiguration, value: PreferencesEntry(RemoteStorageConfiguration(webDocumentsHostDatacenterId: Int32(a[1] as! Int))))
                })
            case "bankCard":
                results.append(try collect(telegram.payments.getBankCardInfo(cardNumber: a[1] as! String)) { info -> Any in
                    guard let info else {
                        return NSNull()
                    }
                    return [info.title, info.urls.map { [$0.title, $0.url] }] as [Any]
                })
            case "rates":
                results.append(try collect(telegram.payments.currencyRates()) { rates -> Any in
                    guard let rates else {
                        return NSNull()
                    }
                    return rates.map { [$0.currency, $0.rate] as [Any] }
                })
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
