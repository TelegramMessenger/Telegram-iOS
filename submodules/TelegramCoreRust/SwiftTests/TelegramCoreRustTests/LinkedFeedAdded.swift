#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func position(_ value: Any) -> EngineFeedPosition {
    let fields = value as! [Any]
    return EngineFeedPosition(date: fields[0] as! Int32, peerId: peerId(fields[1]), id: fields[2] as! Int32)
}

private func positionValue(_ position: EngineFeedPosition?) -> Any {
    optional(position.map { [$0.date, $0.peerId.id._internalGetInt64Value(), $0.id] as [Any] })
}

private func entryValue(_ entry: EngineFeedEntry) -> Any {
    [entry.position.peerId.id._internalGetInt64Value(), entry.position.date, entry.position.id, entry.messageIds.map { $0.id }, optional(entry.groupingKey)] as [Any]
}

private func stateValue(_ state: AddedFeedContext.State) -> [String: Any] {
    ["entries": state.entries.map(entryValue), "newer": state.hasNewer, "older": state.hasOlder, "read": positionValue(state.readMaxPosition),
     "newest": positionValue(state.newestKnownPosition), "loading": [state.isLoadingInitial, state.isLoadingNewer, state.isLoadingOlder],
     "error": state.hasError, "generation": state.windowGeneration, "top": state.windowAnchor == .top,
     "mark": positionValue(state.windowReadMarkPosition), "snapshot": state.didLoadSnapshot]
}

private func matches(_ state: AddedFeedContext.State, _ condition: [String: Any]) -> Bool {
    let value = stateValue(state)
    return condition.allSatisfy { key, expected in
        switch key {
        case "newestId": return state.newestKnownPosition?.id == expected as? Int32
        case "readId": return state.readMaxPosition?.id == expected as? Int32
        default: return (value[key] as! NSObject).isEqual(expected)
        }
    }
}

private func waitRequests(_ engine: ScriptedEngine, _ method: String, _ count: Int) {
    let deadline = Date().addingTimeInterval(20.0)
    while engine.payloads(method).count < count && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func settle() {
    let deadline = Date().addingTimeInterval(0.2)
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedFeedAdded(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let feed = TelegramEngine(account: account).feed
        let filterId = input["filter"] as! Int32
        var context: AddedFeedContext?
        var jumps: [Bool] = []
        var gates: [String: DispatchGroup] = [:]
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "enqueue":
                engine.enqueue(action[1] as! String, (action[2] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    if let held = value as? [String: Any] {
                        let gate = DispatchGroup()
                        gate.enter()
                        gates[held["gate"] as! String] = gate
                        return .after(gate, delay: .milliseconds(0), Data(held["data"] as! [UInt8]))
                    }
                    return .value(Data(value as! [UInt8]))
                })
            case "open": context = feed.addedFeedContext(filterId: filterId, requestsHeld: action[1] as! Bool)
            case "close":
                context = nil
                settle()
            case "wait":
                let condition = action[1] as! [String: Any]
                trace.append(stateValue(try host.first(context!.state |> filter { matches($0, condition) })))
                _ = try host.first(context!.state)
            case "now": trace.append(stateValue(try host.first(context!.state)))
            case "release": context!.releaseRequests()
            case "newer": context!.loadNewer(force: action[1] as! Bool)
            case "older": context!.loadOlder()
            case "reload": context!.reload()
            case "revalidate": context!.revalidate()
            case "read": context!.markRead(upTo: position(action[1]))
            case "readAll": context!.markAllRead()
            case "jump":
                trace.append(try host.first(Signal<Bool, NoError> { subscriber in
                    context!.jumpToNewest { value in
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }))
            case "jumpAsync": context!.jumpToNewest { jumps.append($0) }
            case "jumps":
                let deadline = Date().addingTimeInterval(20.0)
                while jumps.count < action[1] as! Int && Date() < deadline {
                    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
                }
                trace.append(jumps)
            case "open reply": gates.removeValue(forKey: action[1] as! String)!.leave()
            case "barrier":
                engine.enqueue("help.getNearestDc", [.error("FIXTURE_BARRIER")])
                _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
                _ = try host.first(context!.state)
            case "threads":
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    (action[2] as! [Int32]).map { id -> Any in
                        optional(tx.getMessage(MessageId(peerId: peerId(action[1]), namespace: Namespaces.Message.Cloud, id: id))?.threadId)
                    }
                }))
            case "remoteRead":
                let value = position(action[1])
                _ = try host.terminal(account.postbox.transaction { applyFeedReadState(transaction: $0, filterId: filterId, maxPosition: value) })
            case "cache":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    let cached = tx.retrieveItemCacheEntry(id: addedFeedCacheEntryId(filterId: filterId))?.get(CachedAddedFeed.self)
                    return optional(cached.map { ["entries": $0.entries.map(entryValue), "read": positionValue($0.readMaxPosition)] as [String: Any] })
                }))
            case "stored":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    let read = tx.retrieveItemCacheEntry(id: feedReadStateEntryId(filterId: filterId))?.get(FeedReadState.self)
                    let settings = tx.retrieveItemCacheEntry(id: feedSettingsEntryId())?.get(EngineFeedSettings.self)
                    let texts = (action[2] as! [Int32]).map { id -> Any in
                        optional(tx.getMessage(MessageId(peerId: peerId(action[1]), namespace: Namespaces.Message.Cloud, id: id))?.text)
                    }
                    return [positionValue(read?.maxPosition), optional(settings?.filterIds), texts] as [Any]
                }))
            case "waitRequests": waitRequests(engine, action[1] as! String, action[2] as! Int)
            case "settle": settle()
            case "count": trace.append(engine.payloads(action[1] as! String).count)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        context = nil
        settle()
    }
    return ["trace": trace, "requests": requests]
}
#endif
