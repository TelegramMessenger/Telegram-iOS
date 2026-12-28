#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func composeData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func composeStyle(_ value: Any?) -> AiComposeChatStyle? {
    guard let fields = value as? Fields else {
        return nil
    }
    var tone: AiComposeChatStyle.Tone?
    if let parts = fields["tone"] as? [Any] {
        switch parts[0] as! String {
        case "standard":
            tone = .standard(parts[1] as! String)
        case "custom":
            tone = .custom(id: (parts[1] as! NSNumber).int64Value, accessHash: (parts[2] as! NSNumber).int64Value)
        default:
            tone = .slug(parts[1] as! String)
        }
    }
    return AiComposeChatStyle(tone: tone, toLanguage: fields["lang"] as? String, emojify: fields["emojify"] as! Bool, proofread: fields["proofread"] as! Bool)
}

private func composeDescribe(_ style: AiComposeChatStyle?) -> Any {
    guard let style else {
        return NSNull()
    }
    let tone: Any
    switch style.tone {
    case let .standard(type):
        tone = ["standard", type] as [Any]
    case let .custom(id, accessHash):
        tone = ["custom", id, accessHash] as [Any]
    case let .slug(slug):
        tone = ["slug", slug] as [Any]
    case nil:
        tone = NSNull()
    }
    return [tone, style.toLanguage ?? NSNull() as Any, style.emojify, style.proofread, style.isEmpty] as [Any]
}

private func composeOutcome(_ signal: Signal<Never, SetAiComposeChatStyleError>) -> String {
    let done = DispatchSemaphore(value: 0)
    let result = Atomic<String>(value: "timeout")
    let disposable = signal.start(error: { error in
        _ = result.swap(String(describing: error))
        done.signal()
    }, completed: {
        _ = result.swap("completed")
        done.signal()
    })
    defer { disposable.dispose() }
    _ = done.wait(timeout: .now() + 20)
    return result.with { $0 }
}

func observeLinkedMsglastCompose(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        engine.enqueue("aicompose.setChatStyle", (input["replies"] as! [Any]).map { value in
            if let error = value as? String { return .error(error) }
            return .value(composeData(value))
        })
        let core = TelegramEngine(account: account)
        let emissions = Atomic<[Any]>(value: [])
        var watches: [Disposable] = []
        defer { watches.forEach { $0.dispose() } }
        for action in input["actions"] as! [Fields] {
            let peerId = PeerId((action["peer"] as? NSNumber)?.int64Value ?? 0)
            let stored: () throws -> Any = {
                try host.first(account.postbox.transaction { transaction -> Any in
                    transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId)).map { Array($0.data) } ?? NSNull() as Any
                })
            }
            let current: () throws -> Any = {
                composeDescribe(try host.first(core.data.get(TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: peerId))))
            }
            switch action["do"] as! String {
            case "draft":
                let draft = (action["bytes"] as? [NSNumber]).map { _ in Api.parse(TelegramApi.Buffer(data: composeData(action["bytes"]))) as! Api.DraftMessage }
                let style = _internal_aiComposeChatStyle(apiDraft: draft)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    _internal_storeAiComposeChatStyle(transaction: transaction, peerId: peerId, style: style)
                    return true
                })
                trace.append([composeDescribe(style), try current(), try stored()])
            case "raw":
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.setPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId), value: PreferencesEntry(data: composeData(action["bytes"])))
                    return true
                })
                trace.append(try current())
            case "watch":
                watches.append(core.data.subscribe(TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: peerId)).start(next: { style in
                    _ = emissions.modify { $0 + [composeDescribe(style)] }
                }))
                _ = try host.first(account.postbox.transaction { _ in true })
            case "emissions":
                _ = try host.first(account.postbox.transaction { _ in true })
                trace.append(emissions.with { $0 })
            case "set":
                if let newer = action["during"] {
                    let style = composeStyle(newer)
                    engine.route("aicompose.setChatStyle") { _ in
                        _ = account.postbox.transaction { transaction in
                            _internal_storeAiComposeChatStyle(transaction: transaction, peerId: peerId, style: style)
                        }.start()
                        return .error(action["error"] as! String)
                    }
                }
                let outcome = composeOutcome(core.messages.setAiComposeChatStyle(peerId: peerId, style: composeStyle(action["style"])))
                trace.append([outcome, try current(), try stored()])
            default:
                trace.append("unknown")
            }
        }
        requests = engine.payloads("aicompose.setChatStyle").map { Array($0) }
    }
    return ["trace": trace, "requests": requests]
}
#endif
