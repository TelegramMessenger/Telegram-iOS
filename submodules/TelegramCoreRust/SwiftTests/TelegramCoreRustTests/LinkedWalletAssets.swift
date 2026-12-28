#if RUST_REFERENCE
import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias AssetFields = [String: Any]

private func assetCard(_ card: WalletCard) -> [Any] {
    let stickers = card.stickers.map { sticker -> [Any] in
        let c = sticker.coordinates
        return [c.x, c.y, c.width, c.height, c.rotation, c.cornerRadius as Any, sticker.nft.address]
    }
    return [card.address, card.balance, stickers, card.backgroundNft?.address as Any, card.stakedBalance as Any, card.monthlyProfit as Any]
}

private func assetNft(_ value: WalletNftItem) -> [Any] {
    func file(_ file: WalletNftFile?) -> Any {
        file.map { [$0.url, $0.accessHash, $0.size, $0.mimeType] as [Any] } as Any
    }
    return [value.collectionAddress as Any, value.address, value.ownerAddress, value.index, value.name as Any, value.description as Any,
        file(value.image), file(value.imageSmall), file(value.contentUrl), file(value.lottie),
        value.attributes.map { $0.map { [$0.traitType, $0.value] } } as Any, value.extra as Any,
        value.gift.map { [$0.id, $0.giftId, $0.title, $0.number, $0.slug] as [Any] } as Any]
}

private func assetStaking(_ info: WalletStakingInfo) -> [Any] {
    [info.isHalted, info.depositsClosed, info.apr, info.staked, info.available, info.pending, info.roundClosesAt,
        info.dailyProfit as Any, info.monthlyProfit as Any, info.earnedTotal as Any, info.canStake]
}

private func assetState(_ value: WalletState) -> [Any] {
    switch value {
    case let .empty(creating): return ["empty", creating]
    case let .ready(backupEnabled, canExportPhrase, canEnableBackup, address, publicKey, balance):
        return ["ready", backupEnabled, canExportPhrase, canEnableBackup, address, Array(publicKey), balance]
    }
}

private func assetCoordinate(_ value: Any) -> Double {
    if let value = value as? String { return value == "nan" ? .nan : .infinity }
    return (value as! NSNumber).doubleValue
}

private func assetSticker(_ fields: AssetFields) -> WalletCard.InputSticker {
    let c = (fields["at"] as! [Any])
    let radius = c.count > 5 ? assetCoordinate(c[5]) : nil
    return WalletCard.InputSticker(coordinates: .init(x: assetCoordinate(c[0]), y: assetCoordinate(c[1]), width: assetCoordinate(c[2]),
        height: assetCoordinate(c[3]), rotation: assetCoordinate(c[4]), cornerRadius: radius), nftAddress: fields["nft"] as! String)
}

private func assetJSON<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

func observeLinkedWalletAssets(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: AssetFields = [:]
    try host.withAccount { account, engine in
        let wallet = TelegramEngine.Wallet(account: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? AssetFields { return .rpcError(error["code"] as! Int32, error["text"] as! String) }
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
        var card: WalletCard?
        let transfers = Atomic<[[Any]]>(value: [])
        let states = Atomic<[[Any]]>(value: [])
        let events = Atomic<[[Any]]>(value: [])
        let subscriptions = DisposableSet()
        defer { subscriptions.dispose() }
        for a in input["actions"] as! [AssetFields] {
            var address: String { a["address"] as! String }
            switch a["op"] as! String {
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "stickers":
                let stickers = (a["stickers"] as! [AssetFields]).map(assetSticker)
                let signal: Signal<WalletCard, WalletCardUpdateError>
                if let background = a["background"] as? String {
                    signal = wallet.setCardStickers(stickers, backgroundNftAddress: background)
                } else {
                    signal = wallet.setCardStickers(stickers)
                }
                trace.append(try outcome(signal) { value in
                    card = value
                    return assetCard(value)
                })
            case "storeCard":
                let data = CachedUserData().withUpdatedWalletCard((a["present"] as! Bool) ? card! : nil)
                let id = account.peerId
                _ = try host.first(account.postbox.transaction { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in data }) })
            case "card": trace.append(try host.first(wallet.card()).map(assetCard) as Any)
            case "refreshStart":
                let method = a["method"] as! String
                let subscription = wallet.refreshCard().start()
                let sent = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !engine.payloads(method).isEmpty }, object: nil)
                host.wait(for: [sent], timeout: 5)
                subscription.dispose()
                trace.append(true)
            case "nfts":
                let signal = (a["limit"] as? Int32).map { wallet.getNfts(offset: a["offset"] as! String, limit: $0) } ?? wallet.getNfts(offset: a["offset"] as! String)
                trace.append(try outcome(signal) { [$0.items.map(assetNft), $0.nextOffset as Any] as [Any] })
            case "staking": trace.append(try outcome(wallet.getStakingInfo(), assetStaking))
            case "stake":
                let amount = a["amount"] as! Int64
                let signal = (a["unstake"] as! Bool) ? wallet.prepareUnstake(amount: amount, withdrawAll: a["all"] as! Bool)
                    : wallet.prepareStake(amount: amount, stakeAll: a["all"] as! Bool)
                trace.append(try outcome(signal) { [$0.destination, $0.value, Array($0.body)] as [Any] })
            case "saveStaking":
                let info = (a["info"] as? [Any]).map { f in
                    WalletStakingInfo(isHalted: f[0] as! Bool, depositsClosed: f[1] as! Bool, apr: (f[2] as! NSNumber).doubleValue, staked: f[3] as! Int64,
                        available: f[4] as! Int64, pending: f[5] as! Int64, roundClosesAt: f[6] as! Int32, dailyProfit: f[7] as? Int64,
                        monthlyProfit: f[8] as? Int64, earnedTotal: f[9] as? Int64)
                }
                _ = try host.first(wallet.setCachedStakingInfo(address: address, info: info))
            case "cachedStaking": trace.append(try host.first(wallet.getCachedStakingInfo(address: address)).map(assetStaking) as Any)
            case "saveRequests":
                let values = (a["requests"] as! [[Any]]).map {
                    WalletStakingWithdrawalRequest(amount: $0[0] as! Int64, createdAt: $0[1] as! Int32, messageHash: $0[2] as? String)
                }
                _ = try host.first(wallet.setStakingRequests(address: address, requests: values))
            case "requests":
                trace.append(try host.first(wallet.getStakingRequests(address: address)).map { [$0.amount, $0.createdAt, $0.messageHash as Any] as [Any] })
            case "datacenter":
                let id = a["id"] as! Int32
                _ = try host.first(account.postbox.transaction { updateRemoteStorageConfiguration(transaction: $0, configuration: RemoteStorageConfiguration(webDocumentsHostDatacenterId: id)) })
            case "streaming": trace.append(try outcome(wallet.getStreamingUrl()) { [$0.url, $0.expires] as [Any] })
            case "get":
                let signal = (a["query"] as? String).map { wallet.performGetRequest(endpoint: a["endpoint"] as! String, query: $0) }
                    ?? wallet.performGetRequest(endpoint: a["endpoint"] as! String)
                trace.append(try outcome(signal) { $0 })
            case "post":
                let signal = (a["payload"] as? String).map { wallet.performPostRequest(endpoint: a["endpoint"] as! String, payload: $0) }
                    ?? wallet.performPostRequest(endpoint: a["endpoint"] as! String)
                trace.append(try outcome(signal) { $0 })
            case "decodeAction":
                do {
                    let value = try JSONDecoder().decode(WalletOnchainGiftAction.self, from: Data((a["json"] as! String).utf8))
                    trace.append([try assetJSON(value), value.offer?.offerAddress as Any] as [Any])
                } catch {
                    trace.append("invalid")
                }
            case "decodeNft":
                let value = try JSONDecoder().decode(WalletNftItem.self, from: Data((a["json"] as! String).utf8))
                let data = try JSONEncoder().encode(value)
                let keys = (try JSONSerialization.jsonObject(with: data) as! AssetFields).keys.sorted()
                let again = try JSONDecoder().decode(WalletNftItem.self, from: data)
                trace.append([assetNft(value), keys, again == value] as [Any])
            case "listen":
                subscriptions.add(wallet.transferUpdates().start(next: { updates in
                    _ = transfers.modify { current in
                        current + updates.map { update -> [Any] in
                            switch update {
                            case let .sentTransaction(transfer, transaction):
                                return ["sent", transfer.gasless, transfer.msgHash, transaction?.id as Any]
                            case let .gaslessInfo(info):
                                return ["gasless", info.available, info.left, info.resetAt, info.minAmount, info.relayerAddress]
                            }
                        }
                    }
                }))
                subscriptions.add(wallet.stateUpdates().start(next: { value in
                    _ = states.modify { $0 + [assetState(value)] }
                }))
                subscriptions.add(wallet.tonConnectUpdates().start(next: { values in
                    _ = events.modify { current in
                        current + values.map { event -> [Any] in
                            switch event {
                            case let .session(session): return ["session", session.id, session.flags]
                            case let .pendingDisconnect(ids): return ["disconnect", ids]
                            case let .request(request): return ["request", request.sessionId]
                            }
                        }
                    }
                }))
                let peerId = account.peerId
                _ = try host.first(account.postbox.transaction {
                    $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                })
                account.stateManager.reset()
            case "push":
                trace.append(try outcome(wallet.getGaslessInfo()) { [$0.left] })
                let expected = a["states"] as! Int
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    states.with { $0.count } >= expected && events.with { !$0.isEmpty } && transfers.with { !$0.isEmpty }
                }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 5)
                trace.append([transfers.swap([]), states.swap([]), events.swap([])] as [Any])
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys where !method.hasPrefix("updates.") { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as AssetFields
}
#endif
