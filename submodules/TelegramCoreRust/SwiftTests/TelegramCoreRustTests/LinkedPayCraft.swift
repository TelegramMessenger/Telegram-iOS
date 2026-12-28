#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func craftCode(_ item: ProfileGiftsContext.State.StarGift) -> String {
    var code: String
    switch item.gift {
    case let .generic(gift): code = "g\(gift.id)"
    case let .unique(gift): code = gift.slug
    }
    switch item.reference {
    case let .peer(_, id): code += "#\(id)"
    case let .message(messageId): code += "#m\(messageId.peerId.id._internalGetInt64Value()):\(messageId.id)"
    case let .slug(slug): code += "#\(slug)"
    case .none: code += "#-"
    }
    return code
}

private func craftState(_ state: CraftGiftsContext.State) -> [Any] {
    let data: Any
    switch state.dataState {
    case .loading: data = "loading"
    case let .ready(canLoadMore, nextOffset): data = [canLoadMore, nextOffset as Any] as [Any]
    }
    return [state.gifts.map(craftCode), state.count, data]
}

func observeLinkedPayCraft(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var emissions: [Any] = []
    var outcomes: [Any] = []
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
        var context: CraftGiftsContext?
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        func reference(_ value: Any) -> StarGiftReference {
            let fields = value as! [Any]
            switch fields[0] as! String {
            case "peer": return .peer(peerId: PeerId(fields[1] as! Int64), id: fields[2] as! Int64)
            case "msg": return .message(messageId: MessageId(peerId: PeerId(fields[1] as! Int64), namespace: Namespaces.Message.Cloud, id: Int32(fields[2] as! Int)))
            default: return .slug(slug: fields[1] as! String)
            }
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
                context = CraftGiftsContext(account: account, giftId: a[1] as! Int64, limit: Int32(a[2] as! Int))
                disposable.set(context!.state.start(next: { emissions.append(craftState($0)) }))
            case "wait": try wait(a[1] as! Int)
            case "more": context!.loadMore()
            case "reload": context!.reload()
            case "remove": context!.removeGifts(references: (a[1] as! [Any]).map(reference))
            case "current": outcomes.append(context!.currentState.map(craftState) as Any)
            case "craft":
                var values: [String] = []
                let signal = context!.craft(references: (a[1] as! [Any]).map(reference))
                let result = try host.first(signal
                |> map { value -> String? in
                    values.append(craftCode(value))
                    return nil
                }
                |> then(Signal<String?, CraftStarGiftError>.single("ok"))
                |> `catch` { error -> Signal<String?, NoError> in
                    switch error {
                    case .generic: return .single("generic")
                    case let .tooEarly(value): return .single("tooEarly \(value)")
                    case .craftFailed: return .single("craftFailed")
                    case .unavailable: return .single("unavailable")
                    }
                }
                |> filter { $0 != nil })
                outcomes.append((values + [result!]).joined(separator: " "))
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
