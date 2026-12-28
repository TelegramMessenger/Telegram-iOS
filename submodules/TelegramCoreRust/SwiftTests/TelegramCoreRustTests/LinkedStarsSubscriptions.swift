#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func describe(_ state: StarsSubscriptionsContext.State) -> Fields {
    ["rows": state.subscriptions.map { [$0.id, $0.flags.rawValue] as [Any] }, "balance": [state.balance.value, Int64(state.balance.nanos)],
     "more": state.canLoadMore, "loading": state.isLoading]
}

func observeLinkedStarsSubscriptions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        let payments = TelegramEngine(account: account).payments
        var balance: StarsContext?
        var subscriptions: [String: StarsSubscriptionsContext] = [:]
        func barrier() throws {
            _ = try host.first(account.postbox.transaction { _ in true })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        }
        func wait(_ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 20)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        for action in input["actions"] as! [Fields] {
            let name = action["name"] as? String ?? ""
            switch action["op"] as! String {
            case "seed":
                try host.seedUsers((action["peers"] as! [NSNumber]).map(\.int64Value), in: account)
            case "enqueue":
                engine.enqueue(action["method"] as! String, (action["replies"] as! [[NSNumber]]).map { .value(Data($0.map(\.uint8Value))) })
            case "balance":
                balance = payments.peerStarsContext()
                _ = try host.first(balance!.state |> filter { $0 != nil })
            case "open":
                let missing = action["missing"] as! Bool
                if action["context"] != nil {
                    subscriptions[name] = payments.peerStarsSubscriptionsContext(starsContext: balance, missingBalance: missing)
                } else {
                    subscriptions[name] = payments.peerStarsSubscriptionsContext(starsContext: nil, missingBalance: missing)
                }
            case "more":
                subscriptions[name]!.loadMore()
            case "load":
                subscriptions[name]!.load(force: action["force"] as! Bool)
            case "update":
                subscriptions[name]!.updateSubscription(id: action["id"] as! String, cancel: action["cancel"] as! Bool)
            case "state":
                try barrier()
                trace.append(describe(try host.first(subscriptions[name]!.state)))
            case "wait":
                let ids = action["ids"] as! [String]
                let state = try host.first(subscriptions[name]!.state |> filter { !$0.isLoading && $0.subscriptions.map(\.id) == ids })
                trace.append(describe(state))
            case "requests":
                let method = action["method"] as! String
                let count = (action["count"] as! NSNumber).intValue
                wait { engine.payloads(method).count >= count }
                try barrier()
                trace.append(engine.payloads(method).count)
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
