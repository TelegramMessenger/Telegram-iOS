#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func withdrawalError(_ error: RequestStarGiftWithdrawalError) -> String {
    switch error {
    case .generic: return "generic"
    case .twoStepAuthMissing: return "twoStepAuthMissing"
    case let .twoStepAuthTooFresh(value): return "twoStepAuthTooFresh \(value)"
    case let .authSessionTooFresh(value): return "authSessionTooFresh \(value)"
    case .limitExceeded: return "limitExceeded"
    case .requestPassword: return "requestPassword"
    case .invalidPassword: return "invalidPassword"
    case let .serverProvided(text): return "serverProvided \(text)"
    }
}

private func withdrawError(_ error: WithdrawStarGiftError) -> String {
    switch error {
    case .generic: return "generic"
    case .twoStepAuthMissing: return "twoStepAuthMissing"
    case let .twoStepAuthTooFresh(value): return "twoStepAuthTooFresh \(value)"
    case let .authSessionTooFresh(value): return "authSessionTooFresh \(value)"
    case .limitExceeded: return "limitExceeded"
    case .requestPassword: return "requestPassword"
    case .invalidPassword: return "invalidPassword"
    case let .serverProvided(text): return "serverProvided \(text)"
    }
}

private func withdrawalTokenEntry() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: 1)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key)
}

func observeLinkedPayWithdraw(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
        func finished<E>(_ signal: Signal<Never, E>, _ describe: @escaping (E) -> String) throws -> String {
            return try host.first(signal
            |> map { _ -> String in }
            |> then(Signal<String, E>.single("ok"))
            |> `catch` { error -> Signal<String, NoError> in .single(describe(error)) })
        }
        func reference(_ value: Any) -> StarGiftReference {
            let fields = value as! [Any]
            if fields[0] as! String == "peer" {
                return .peer(peerId: PeerId(fields[1] as! Int64), id: fields[2] as! Int64)
            }
            return .slug(slug: fields[1] as! String)
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "token":
                let token = TemporaryTwoStepPasswordToken(token: Data(a[2] as! [UInt8]), validUntilDate: Int32(a[1] as! Int), requiresBiometrics: false)
                _ = try host.first(account.postbox.transaction { transaction in
                    if let entry = CodableEntry(token) {
                        transaction.putItemCacheEntry(id: withdrawalTokenEntry(), entry: entry)
                    }
                })
            case "cachedToken":
                results.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let token = transaction.retrieveItemCacheEntry(id: withdrawalTokenEntry())?.get(TemporaryTwoStepPasswordToken.self) else {
                        return NSNull()
                    }
                    return Array(token.token)
                }))
            case "check":
                results.append(try finished(telegram.payments.checkStarGiftWithdrawalAvailability(reference: reference(a[1])), withdrawalError))
            case "url":
                results.append(try host.first(telegram.payments.requestStarGiftWithdrawalUrl(reference: reference(a[1]), password: a[2] as? String)
                |> map { "url \($0)" }
                |> `catch` { error -> Signal<String, NoError> in .single(withdrawalError(error)) }))
            case "withdraw":
                results.append(try finished(telegram.payments.withdrawStarGift(reference: reference(a[1]), keepOnProfile: a[2] as! Bool, password: a[3] as? String), withdrawError))
            case "cachedGifts":
                results.append(try host.first(telegram.payments.cachedStarGifts()
                |> map { gifts -> Any in
                    guard let gifts else {
                        return NSNull()
                    }
                    return gifts.map { gift -> Any in
                        switch gift {
                        case let .generic(gift): return "g\(gift.id)"
                        case let .unique(gift): return gift.slug
                        }
                    }
                }))
            case "keepUpdated":
                results.append(try host.terminal(telegram.payments.keepStarGiftsUpdated()))
            case "managed":
                let disposable = managedStarGiftsUpdates(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start()
                defer { disposable.dispose() }
                let deadline = Date(timeIntervalSinceNow: 20)
                while engine.payloads("payments.getStarGifts").count < a[1] as! Int {
                    guard Date() < deadline else { throw CocoaError(.userCancelled) }
                    _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                }
                results.append(engine.payloads("payments.getStarGifts").count)
            case "itemFile":
                guard let api = Api.parse(Buffer(data: Data(a[1] as! [UInt8]))) as? Api.StarGift, let gift = StarGift(apiStarGift: api), case let .unique(unique) = gift else {
                    throw CocoaError(.coderReadCorrupt)
                }
                results.append(unique.itemFile.map { $0.fileId.id } as Any)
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
