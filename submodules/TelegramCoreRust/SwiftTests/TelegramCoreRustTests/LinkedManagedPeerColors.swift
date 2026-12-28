#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func colorNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func colorPackValue(_ pack: EngineAvailableColorOptions.MultiColorPack) -> Any {
    return pack.colors.map { Int64($0) }
}

private func colorOptionValue(_ option: EngineAvailableColorOptions.ColorOption?) -> Any {
    guard let option else {
        return NSNull()
    }
    return [colorPackValue(option.palette), colorPackValue(option.background), option.stories.map(colorPackValue) ?? NSNull()] as [Any]
}

private func colorOptionsValue(_ options: EngineAvailableColorOptions) -> Any {
    let entries = options.options.map { option -> Any in
        return [option.key, colorOptionValue(option.value.light), colorOptionValue(option.value.dark), option.value.isHidden, option.value.requiredChannelMinBoostLevel.map { $0 as Any } ?? NSNull(), option.value.requiredGroupMinBoostLevel.map { $0 as Any } ?? NSNull()] as [Any]
    }
    return [options.hash, entries] as [Any]
}

private func colorMultiPack(_ value: Any) -> EngineAvailableColorOptions.MultiColorPack {
    return EngineAvailableColorOptions.MultiColorPack(colors: (value as! [Any]).map { UInt32(colorNumber($0)) })
}

private func colorOption(_ value: Any) -> EngineAvailableColorOptions.ColorOption {
    let fields = value as! [Any]
    return EngineAvailableColorOptions.ColorOption(palette: colorMultiPack(fields[0]), background: colorMultiPack(fields[1]), stories: fields[2] is NSNull ? nil : colorMultiPack(fields[2]))
}

private func colorOptions(_ value: Any) -> EngineAvailableColorOptions {
    let root = value as! [Any]
    let options = (root[1] as! [[Any]]).map { fields -> EngineAvailableColorOptions.Option in
        let pack = EngineAvailableColorOptions.ColorOptionPack(light: colorOption(fields[1]), dark: fields[2] is NSNull ? nil : colorOption(fields[2]), isHidden: fields[3] as! Bool, requiredChannelMinBoostLevel: fields[4] is NSNull ? nil : Int32(colorNumber(fields[4])), requiredGroupMinBoostLevel: fields[5] is NSNull ? nil : Int32(colorNumber(fields[5])))
        return EngineAvailableColorOptions.Option(key: Int32(colorNumber(fields[0])), value: pack)
    }
    return EngineAvailableColorOptions(hash: Int32(colorNumber(root[0])), options: options)
}

private func colorOutcome(_ outcome: RefreshOutcome) -> Any {
    switch outcome {
    case .answered: return "answered"
    case .refused: return "refused"
    case .failed: return "failed"
    }
}

func observeLinkedManagedPeerColors(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    if let pairs = input["pairs"] as? [[Any]] {
        result["equal"] = pairs.map { pair -> Any in
            let left = colorOptions(pair[0])
            let right = colorOptions(pair[1])
            let parts = zip(left.options, right.options).map { a, b -> Any in
                return [a == a, a == b, a.value == a.value, a.value == b.value, a.value.light == a.value.light, a.value.light == b.value.light, a.value.light.palette == a.value.light.palette, a.value.light.palette == b.value.light.palette] as [Any]
            }
            return [left == left, left == right, parts] as [Any]
        }
        return result
    }
    try host.withAccount { account, engine in
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String {
                    return .error(error)
                }
                if let failure = value as? [String: Any] {
                    return .rpcError(Int32(colorNumber(failure["code"]!)), failure["error"] as! String)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        func stored() throws -> [Any] {
            return try host.first(account.postbox.transaction { transaction -> [Any] in
                return [colorOptionsValue(_internal_cachedAvailableColorOptions(transaction: transaction, scope: .replies)), colorOptionsValue(_internal_cachedAvailableColorOptions(transaction: transaction, scope: .profile))]
            })
        }
        let seeded = input["seed"] as? [String: Any] ?? [:]
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            if let value = seeded["replies"] {
                _internal_setCachedAvailableColorOptions(transaction: transaction, scope: .replies, value: colorOptions(value))
            }
            if let value = seeded["profile"] {
                _internal_setCachedAvailableColorOptions(transaction: transaction, scope: .profile, value: colorOptions(value))
            }
        })
        let lock = NSLock()
        var observed: [String: [Any]] = ["replies": [], "profile": []]
        let observers = DisposableSet()
        for (name, scope) in [("replies", PeerColorsScope.replies), ("profile", PeerColorsScope.profile)] {
            observers.add(_internal_observeAvailableColorOptions(postbox: account.postbox, scope: scope).start(next: { value in
                lock.lock()
                observed[name]!.append(colorOptionsValue(value))
                lock.unlock()
            }))
        }
        defer { observers.dispose() }
        _ = try stored()

        if input["action"] as! String == "loop" {
            let task = managedPeerColorUpdates(postbox: account.postbox, network: account.network).start()
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline {
                lock.lock()
                let ready = observed.values.allSatisfy { $0.count >= 2 }
                lock.unlock()
                if ready {
                    break
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            Thread.sleep(forTimeInterval: 0.5)
            task.dispose()
        } else {
            let scope: PeerColorsScope = input["scope"] as! String == "profile" ? .profile : .replies
            result["outcome"] = colorOutcome(try host.first(synchronizePeerColorsOnce(postbox: account.postbox, network: account.network, scope: scope, sendsHash: input["sendsHash"] as! Bool)))
        }
        result["stored"] = try stored()
        result["cached"] = [colorOptionsValue(try host.first(_internal_cachedAvailableColorOptions(postbox: account.postbox, scope: .replies))), colorOptionsValue(try host.first(_internal_cachedAvailableColorOptions(postbox: account.postbox, scope: .profile)))]
        lock.lock()
        result["observed"] = observed
        lock.unlock()
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}
#endif
