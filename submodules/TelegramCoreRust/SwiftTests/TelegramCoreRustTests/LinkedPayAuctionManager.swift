#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func auctionSummary(_ state: GiftAuctionContext.State) -> [Any] {
    var version: Any = "finished"
    if case let .ongoing(value, _, _, _, _, _, _, _, _, _, _, _) = state.auctionState {
        version = value
    }
    return [state.gift.giftId, version, state.myState.acquiredCount, state.myState.bidAmount.map { $0 as Any } ?? NSNull()]
}

func observeLinkedPayAuctionManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try host.withAccount { account, engine in
        var table: [Data: ScriptedEngine.Reply] = [:]
        for entry in input["states"] as! [[Any]] {
            let request = Data(entry[0] as! [UInt8])
            if let error = entry[1] as? String {
                table[request] = .error(error)
            } else {
                table[request] = .value(Data(entry[1] as! [UInt8]))
            }
        }
        engine.route("payments.getStarGiftAuctionState") { table[$0] ?? .error("UNSCRIPTED") }
        engine.enqueue("payments.getStarGiftActiveAuctions", (input["active"] as! [[UInt8]]).map { .value(Data($0)) })
        _ = try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
        })
        var manager: GiftAuctionsManager?
        var contexts: [String: GiftAuctionContext] = [:]
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "manager":
                manager = GiftAuctionsManager(account: account)
            case "start":
                let api = Api.parse(TelegramApi.Buffer(data: Data(step[2] as! [UInt8]))) as! Api.StarGift
                contexts[step[1] as! String] = GiftAuctionContext(account: account, gift: StarGift(apiStarGift: api)!)
            case "push":
                let parsed = Api.parse(TelegramApi.Buffer(data: Data(step[1] as! [UInt8]))) as! Api.Updates
                guard case let .updateShort(short) = parsed else { throw CocoaError(.fileReadCorruptFile) }
                account.stateManager.addUpdateGroups([.withDate(updates: [short.update], date: short.date, users: [], chats: [])])
            case "requests":
                let method = step[1] as! String
                let deadline = Date(timeIntervalSinceNow: 10)
                while engine.payloads(method).count < step[2] as! Int {
                    guard Date() < deadline else { throw CocoaError(.userCancelled) }
                    _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                }
                results.append(engine.payloads(method).map { [UInt8]($0) })
            case "lookup":
                contexts[step[1] as! String] = try host.first(manager!.auctionContext(for: .giftId(step[2] as! Int64)))
            case "state":
                let acquired = Int32(step[2] as! Int)
                let state = try host.first(contexts[step[1] as! String]!.state |> filter { $0?.myState.acquiredCount == acquired })
                results.append(auctionSummary(state!))
            case "version":
                let version = Int32(step[2] as! Int)
                let state = try host.first(contexts[step[1] as! String]!.state |> filter { state in
                    if case let .ongoing(value, _, _, _, _, _, _, _, _, _, _, _)? = state?.auctionState {
                        return value == version
                    }
                    return false
                })
                results.append(auctionSummary(state!))
            case "empty":
                results.append(try host.first(contexts[step[1] as! String]!.state) == nil)
            case "listed":
                let count = step[1] as! Int
                results.append(try host.first(manager!.state |> filter { $0.count == count }).map(auctionSummary))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        manager = nil
        contexts.removeAll()
    }
    return results
}
#endif
