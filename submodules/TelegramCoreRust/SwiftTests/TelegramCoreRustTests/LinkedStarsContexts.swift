#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func message(_ id: MessageId?) -> Any {
    id.map { [$0.peerId.toInt64(), Int64($0.id)] as Any } ?? NSNull()
}

private func rows(_ values: [StarsContext.State.Transaction]) -> [Any] {
    values.map { value -> Any in
        [value.flags.contains(.isLocal) ? "local" : value.id, value.count.amount.value, value.flags.rawValue,
         message(value.paidMessageId), message(value.giveawayMessageId)] as [Any]
    }
}

private func balanceState(_ state: StarsContext.State?) -> Any {
    guard let state else { return NSNull() }
    return ["flags": state.flags.rawValue, "balance": [state.balance.value, Int64(state.balance.nanos)], "rows": rows(state.transactions),
            "more": state.canLoadMoreTransactions, "subscriptions": [state.subscriptions.count, state.canLoadMoreSubscriptions ? 1 : 0],
            "loading": state.isLoading] as Fields
}

private func historyState(_ state: StarsTransactionsContext.State) -> Any {
    ["rows": rows(state.transactions), "more": state.canLoadMore, "loading": state.isLoading] as Fields
}

private func reply(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String {
        return .error(error)
    }
    return .value(Data((value as! [NSNumber]).map(\.uint8Value)))
}

func observeLinkedStarsContexts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        let payments = TelegramEngine(account: account).payments
        var balances: [String: StarsContext] = [:]
        var histories: [String: StarsTransactionsContext] = [:]
        var listeners: [String: (Atomic<Int>, Atomic<Bool>, Disposable)] = [:]
        defer {
            for listener in listeners.values {
                listener.2.dispose()
            }
        }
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
                engine.enqueue(action["method"] as! String, (action["replies"] as! [Any]).map(reply))
            case "open":
                balances[name] = action["ton"] as! Bool ? payments.peerTonContext() : payments.peerStarsContext()
            case "load":
                balances[name]!.load(force: action["force"] as! Bool)
            case "add":
                balances[name]!.add(balance: StarsAmount(value: number(action["amount"]), nanos: 0), addTransaction: action["transaction"] as! Bool)
            case "current":
                try barrier()
                trace.append(balanceState(balances[name]!.currentState))
            case "wait":
                let value = number(action["balance"])
                let state = try host.first(balances[name]!.state |> filter { $0?.balance.value == value })
                trace.append(balanceState(state))
            case "history":
                let subject: StarsTransactionsContext.Subject
                if let source = action["context"] as? String {
                    subject = .starsContext(balances[source]!)
                } else if let source = action["source"] as? String {
                    subject = .starsTransactionsContext(histories[source]!)
                } else {
                    subject = .peer(peerId: PeerId(number(action["peer"])), ton: action["ton"] as! Bool)
                }
                let modes: [String: StarsTransactionsContext.Mode] = ["all": .all, "incoming": .incoming, "outgoing": .outgoing]
                histories[name] = payments.peerStarsTransactionsContext(subject: subject, mode: modes[action["mode"] as! String]!)
            case "more":
                histories[name]!.loadMore()
            case "reload":
                histories[name]!.reload()
            case "rows":
                try barrier()
                let current = histories[name]!.currentState!
                let streamed = try host.first(histories[name]!.state)
                precondition(current == streamed)
                trace.append(historyState(current))
            case "listen":
                let values = Atomic<Int>(value: 0)
                let completed = Atomic<Bool>(value: false)
                let disposable = balances[name]!.onUpdate.start(next: {
                    _ = values.modify { $0 + 1 }
                }, completed: {
                    _ = completed.swap(true)
                })
                listeners[action["key"] as! String] = (values, completed, disposable)
            case "heard":
                try barrier()
                let listener = listeners[action["key"] as! String]!
                trace.append([listener.0.with { $0 }, listener.1.with { $0 } ? 1 : 0])
            case "online":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000),
                        state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 7200, seq: 0), invalidatedChannels: []))
                })
                account.stateManager.reset()
                wait { !engine.payloads("updates.getDifference").isEmpty }
                try barrier()
            case "push":
                let data = Data((action["bytes"] as! [NSNumber]).map(\.uint8Value))
                account.stateManager.addUpdates(Api.parse(TelegramApi.Buffer(data: data)) as! Api.Updates)
                try barrier()
            case "requests":
                let method = action["method"] as! String
                let count = Int(number(action["count"]))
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
