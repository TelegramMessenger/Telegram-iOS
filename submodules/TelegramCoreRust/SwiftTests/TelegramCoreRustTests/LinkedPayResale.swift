#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func resaleAttribute(_ value: ResaleGiftsContext.Attribute) -> [Any] {
    switch value {
    case let .model(id): return ["model", id]
    case let .pattern(id): return ["pattern", id]
    case let .backdrop(id): return ["backdrop", Int64(id)]
    }
}

private func resaleSorting(_ value: ResaleGiftsContext.Sorting) -> String {
    switch value {
    case .date: return "date"
    case .value: return "value"
    case .valueDescending: return "valueDescending"
    case .number: return "number"
    }
}

private func resaleSorting(named value: Any) -> ResaleGiftsContext.Sorting {
    switch value as! String {
    case "date": return .date
    case "value": return .value
    case "number": return .number
    default: return .valueDescending
    }
}

private func resaleGifts(_ gifts: [TelegramCore.StarGift]) -> [Any] {
    gifts.map { gift -> Any in
        guard case let .unique(unique) = gift else { return NSNull() }
        let prices = (unique.resellAmounts ?? []).map { [$0.amount.value, Int64($0.amount.nanos), Int64($0.currency.rawValue)] }
        return [unique.slug, prices, unique.resellForTonOnly] as [Any]
    }
}

private func resaleState(_ state: ResaleGiftsContext.State) -> [Any] {
    let attributes = state.attributes.map { attribute -> Any in
        switch attribute {
        case let .model(name, _, _, _): return ["model", name]
        case let .pattern(name, _, _): return ["pattern", name]
        case let .backdrop(name, _, _, _, _, _, _): return ["backdrop", name]
        case .originalInfo: return ["originalInfo"]
        }
    }
    let counts = state.attributeCount.map { resaleAttribute($0.key) + [$0.value] }.sorted {
        ($0[0] as! String, $0[1] as! Int64) < ($1[0] as! String, $1[1] as! Int64)
    }
    let data: Any
    switch state.dataState {
    case .loading: data = "loading"
    case let .ready(canLoadMore, nextOffset): data = [canLoadMore, nextOffset as Any] as [Any]
    }
    return [resaleSorting(state.sorting), state.filterAttributes.map(resaleAttribute), state.currencyFilter.rawValue, resaleGifts(state.gifts), attributes, counts, state.count as Any, state.unlistedCount as Any, data, state.giftIds, state.query as Any, state.starsOnly]
}

private func resaleAmount(_ value: Any) -> CurrencyAmount? {
    guard let fields = value as? [Int64] else { return nil }
    return CurrencyAmount(amount: StarsAmount(value: fields[0], nanos: 0), currency: fields[1] == 1 ? .ton : .stars)
}

func observeLinkedPayResale(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var emissions: [Any] = []
    var outcomes: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        var held: [String: DispatchGroup] = [:]
        defer { held.values.forEach { $0.leave() } }
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let fields = value as? [String: [UInt8]] {
                    let group = DispatchGroup()
                    group.enter()
                    held[method] = group
                    return .after(group, delay: .milliseconds(0), Data(fields["held"]!))
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        try host.seedUsers([55], in: account)
        var context: ResaleGiftsContext?
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        func outcome<E>(_ signal: Signal<Never, E>) throws -> String {
            try host.first(signal
            |> mapToSignal { _ -> Signal<String, E> in .complete() }
            |> then(Signal<String, E>.single("ok"))
            |> `catch` { error -> Signal<String, NoError> in .single(String(describing: error)) })
        }
        func wait(_ count: Int) throws {
            let deadline = Date(timeIntervalSinceNow: 20)
            while emissions.count < count {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "open":
                let source: ResaleGiftsContext.Source = (a[1] as? Int64).map { .collection(giftId: $0) } ?? .market
                context = ResaleGiftsContext(account: account, source: source, forCrafting: a[2] as! Bool, initialSorting: resaleSorting(named: a[3]), currencyFilter: .init(rawValue: Int32(a[4] as! Int)), onchainFixedSalesOnly: a[5] as! Bool, ownListingsExcluded: a[6] as! Bool)
                disposable.set(context!.state.start(next: { emissions.append(resaleState($0)) }))
            case "wait": try wait(a[1] as! Int)
            case "more": context!.loadMore()
            case "reload": context!.reload()
            case "sorting": context!.updateSorting(resaleSorting(named: a[1]))
            case "currency": context!.updateCurrencyFilter(.init(rawValue: Int32(a[1] as! Int)))
            case "attributes": context!.updateFilterAttributes((a[1] as! [[Any]]).map { fields in
                let id = fields[1] as! Int64
                switch fields[0] as! String {
                case "model": return .model(id)
                case "pattern": return .pattern(id)
                default: return .backdrop(Int32(id))
                }
            })
            case "gifts": context!.updateGiftIds(a[1] as! [Int64])
            case "query": context!.updateQuery(a[1] as? String)
            case "remove":
                let slug = a[1] as! String
                let gift = context!.currentState!.gifts.first { gift in
                    if case let .unique(unique) = gift { return unique.slug == slug }
                    return false
                }
                context!.removeStarGift(gift: gift!)
            case "buy": outcomes.append(try outcome(context!.buyStarGift(slug: a[1] as! String, peerId: host.fixtureUser(a[2] as! Int64).id, price: resaleAmount(a[3]), hideName: a[4] as! Bool, text: a[5] as? String)))
            case "resell": outcomes.append(try outcome(context!.updateStarGiftResellPrice(slug: a[1] as! String, price: resaleAmount(a[2]))))
            case "current": outcomes.append(resaleGifts(context!.currentState!.gifts))
            case "removeGeneric":
                let bytes = Data(a[1] as! [UInt8])
                guard let api = Api.parse(Buffer(data: bytes)) as? Api.StarGift, let gift = StarGift(apiStarGift: api) else {
                    throw CocoaError(.coderReadCorrupt)
                }
                context!.removeStarGift(gift: gift)
            case "buyReleased":
                let ended = Atomic<[String]>(value: [])
                func started(_ signal: Signal<Never, BuyStarGiftError>) -> Disposable {
                    signal.start(error: { error in _ = ended.modify { $0 + [String(describing: error)] } },
                        completed: { _ = ended.modify { $0 + ["ok"] } })
                }
                func spin(until done: () -> Bool) throws {
                    let deadline = Date(timeIntervalSinceNow: 20)
                    while !done() {
                        guard Date() < deadline else { throw CocoaError(.userCancelled) }
                        _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                    }
                }
                let running = started(context!.buyStarGift(slug: a[1] as! String, peerId: host.fixtureUser(a[2] as! Int64).id, price: nil, hideName: false, text: nil))
                defer { running.dispose() }
                try spin { !engine.payloads("payments.sendStarsForm").isEmpty }
                disposable.set(nil)
                context = nil
                var drained = false
                DispatchQueue.main.async { drained = true }
                try spin { drained }
                held.removeValue(forKey: "payments.sendStarsForm")!.leave()
                try spin { ended.with { !$0.isEmpty } }
                outcomes.append(ended.with { $0.joined(separator: " ") })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        context = nil
    }
    return ["states": emissions, "outcomes": outcomes, "requests": requests]
}
#endif
