#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias WalletFields = [String: Any]

private func walletPeerSnapshot(_ value: WalletTransactionPeer) -> [Any] {
    switch value {
    case let .user(peer, address, domain): return ["user", peer.id.toInt64(), address, domain as Any]
    case let .channel(peer, address, domain): return ["channel", peer.id.toInt64(), address, domain as Any]
    case let .telegramGift(ownProfile): return ["gift", ownProfile]
    case let .address(address, domain): return ["address", address, domain as Any]
    case let .onramp(address, domain, providerName): return ["onramp", address, domain as Any, providerName]
    case .unsupported: return ["unsupported"]
    }
}

private func walletNftSnapshot(_ value: WalletNftItem) -> [Any] {
    func file(_ file: WalletNftFile?) -> Any {
        file.map { file -> [Any] in
            let resource = file.resource
            return [file.url, file.accessHash, file.size, file.mimeType, resource.url, resource.size as Any, resource.accessHash]
        } as Any
    }
    return [value.collectionAddress as Any, value.address, value.ownerAddress, value.index, value.name as Any, value.description as Any,
        file(value.image), file(value.imageSmall), file(value.contentUrl), file(value.lottie),
        value.attributes.map { $0.map { [$0.traitType, $0.value] } } as Any, value.extra as Any,
        value.gift.map { [$0.id, $0.giftId, $0.title, $0.number, $0.slug] as [Any] } as Any]
}

private func walletTransactionSnapshot(_ value: WalletTransaction) throws -> [Any] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let action = try value.onchainGiftAction.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
    return [value.incoming, value.gasless, value.failed, value.keyChange, value.id, value.amount, value.fee, value.date,
        walletPeerSnapshot(value.peer), value.comment as Any, value.commentEncrypted, value.suspectedSpam, value.txHash as Any,
        value.nft.map(walletNftSnapshot) as Any, action as Any, value.stakingAction?.rawValue as Any,
        value.onchainGiftAction?.offer.map { [$0.offerAddress, $0.counterpartyAddress as Any] as [Any] } as Any]
}

private func walletStateSnapshot(_ value: WalletState) -> [Any] {
    switch value {
    case let .empty(creating): return ["empty", creating]
    case let .ready(backupEnabled, canExportPhrase, canEnableBackup, address, publicKey, balance):
        return ["ready", backupEnabled, canExportPhrase, canEnableBackup, address, Array(publicKey), balance]
    }
}

func observeLinkedWalletHistory(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: WalletFields = [:]
    try host.withAccount { account, engine in
        let wallet = TelegramEngine.Wallet(account: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func outcome<T, E>(_ signal: Signal<T, E>, _ encode: (T) throws -> Any) throws -> Any {
            switch try host.first(dematerialize(signal: signal)) {
            case let .Next(value): return try encode(value)
            case .Completion: return "completed"
            case let .Error(error): return ["error": String(describing: error)]
            }
        }
        func transactions(_ value: WalletTransactions) throws -> Any {
            [value.balance, value.nextOffset as Any, try value.items.map(walletTransactionSnapshot)] as [Any]
        }
        for a in input["actions"] as! [WalletFields] {
            switch a["op"] as! String {
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "state": trace.append(try outcome(wallet.getState(), walletStateSnapshot))
            case "history":
                let signal = wallet.getTransactions(inbound: a["in"] as! Bool, outbound: a["out"] as! Bool, offset: a["offset"] as! String, limit: a["limit"] as! Int32)
                trace.append(try outcome(signal, transactions))
            case "byIds": trace.append(try outcome(wallet.getTransactionsByIDs(ids: a["ids"] as! [String]), transactions))
            case "byHash": trace.append(try outcome(wallet.getTransactionsByMsgHash(msgHash: a["hashes"] as! [String]), transactions))
            case "gasless":
                trace.append(try outcome(wallet.getGaslessInfo()) { [$0.available, $0.left, $0.resetAt, $0.minAmount, $0.relayerAddress] as [Any] })
            case "balance":
                let signal = wallet.getExistingWaltBalance() |> map { [$0] } |> reduceLeft(value: []) { $0 + $1 }
                trace.append(try host.first(signal).map { value in value.map { [$0.hasBalance, $0.url as Any] as [Any] } as Any })
            case "addresses":
                let users = (a["users"] as! [Int64]).map { PeerId($0) }
                let signal: Signal<[WalletUserAddress], WalletGetUserAddressesError>
                if let age = a["age"] as? Int32 {
                    signal = wallet.getUserAddresses(userIds: users, addresses: a["addresses"] as! [String], force: a["force"] as! Bool, ageLimit: age)
                } else {
                    signal = wallet.getUserAddresses(userIds: users, addresses: a["addresses"] as! [String], force: a["force"] as! Bool)
                }
                trace.append(try outcome(signal) { values in values.map { [$0.userId?.toInt64() as Any, $0.address, Array($0.publicKey)] as [Any] } })
            case "cachedPeers":
                let values = try host.first(wallet.getCachedUserAddressPeers(addresses: a["addresses"] as! [String]))
                trace.append(values.map(walletPeerSnapshot).sorted { String(describing: $0) < String(describing: $1) })
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as WalletFields
}
#endif
