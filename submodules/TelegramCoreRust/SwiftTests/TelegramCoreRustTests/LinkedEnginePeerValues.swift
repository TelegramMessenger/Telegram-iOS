#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func user(_ id: PeerId, name: String = "U", bot: Bool = false) -> TelegramUser {
    TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
        botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func settings(_ fields: [String: Any]) -> PeerStatusSettings {
    PeerStatusSettings(flags: PeerStatusSettings.Flags(rawValue: Int32(int(fields["flags"]!))), requestChatTitle: nil,
        botInviterId: fields["inviter"].map(peerId))
}

private func describe(_ value: PeerStatusSettings?) -> Any {
    opt(value.map { $0.flags.rawValue })
}

private func describe(_ data: CachedPeerData?) -> Any {
    if let data = data as? CachedUserData {
        return ["user", describe(data.peerStatusSettings)] as [Any]
    }
    if let data = data as? CachedGroupData {
        return ["group", describe(data.peerStatusSettings)] as [Any]
    }
    if let data = data as? CachedChannelData {
        return ["channel", describe(data.peerStatusSettings)] as [Any]
    }
    if data is CachedSecretChatData {
        return ["secret"] as [Any]
    }
    return NSNull()
}

private func events<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

private func pure(_ a: [Any]) -> Any {
    switch a[0] as! String {
    case "forbidden":
        let values = (a[1] as! [[Any]]).map { TelegramForbiddenInvitePeer(peer: EnginePeer(user(PeerId(int($0[0])))), canInviteWithPremium: $0[1] as! Bool, premiumRequiredToContact: $0[2] as! Bool) }
        return values.map { [$0 == values[0], $0 == $0] }
    case "commands":
        let values = (a[1] as! [[Any]]).map { PeerCommand(peer: EnginePeer(user(PeerId(int($0[0])))), command: BotCommand(text: $0[1] as! String, description: "d")) }
        return [values.map { $0 == values[0] }, Set(values).count, PeerCommands(commands: values) == PeerCommands(commands: values),
            PeerCommands(commands: values) == PeerCommands(commands: [])] as [Any]
    case "usernameErrors":
        return (a[1] as! [String]).map { text -> Any in
            switch BotUsernameServerError(errorDescription: text) {
            case .none: return NSNull()
            case .occupied: return "occupied"
            case .purchaseAvailable: return "purchase"
            case .suffixNotAllowed: return "suffix"
            case .premiumRequired: return "premium"
            case let .suffixLimitExceeded(limit): return ["limit", opt(limit)] as [Any]
            }
        }
    case "webView":
        let results: [Api.JoinChatBotResult] = [.joinChatBotResultApproved, .joinChatBotResultDeclined, .joinChatBotResultQueued, .joinChatBotResultWebView(.init(url: "u"))]
        return results.map { result -> Any in
            switch JoinChatWebViewResult(apiResult: result) {
            case .approved: return "approved"
            case .declined: return "declined"
            case .queued: return "queued"
            case let .webView(url): return ["webView", url] as [Any]
            }
        }
    default:
        preconditionFailure()
    }
}

func observeLinkedEnginePeerValues(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        let gate = DispatchGroup()
        var gated = false
        for (method, values) in input["replies"] as! [String: [[String: Any]]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                let data = Data(value["bytes"] as! [UInt8])
                if value["gated"] as? Bool ?? false {
                    gated = true
                    gate.enter()
                    return .after(gate, delay: .milliseconds(0), data)
                }
                return .value(data)
            })
        }
        defer {
            if gated {
                gate.leave()
            }
        }
        var reporting: Disposable?
        let reported = Atomic<[Any]>(value: [])
        let finished = XCTestExpectation(description: "reported")
        defer { reporting?.dispose() }
        func write(_ body: @escaping (Transaction) -> Void) throws {
            _ = try host.terminal(account.postbox.transaction(body))
        }
        func sent(_ method: String, _ count: Int) throws {
            let deadline = Date().addingTimeInterval(20)
            while scripted.payloads(method).count < count {
                if Date() > deadline {
                    throw CocoaError(.featureUnsupported)
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "user":
                let peer = user(peerId(a[1]), bot: a.count > 2 && a[2] as! Bool)
                try write { $0.updatePeersInternal([peer], update: { _, updated in updated }) }
            case "secret":
                let peer = TelegramSecretChat(id: peerId(a[1]), creationDate: 1, regularPeerId: peerId(a[2]), accessHash: 9, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
                try write { $0.updatePeersInternal([peer], update: { _, updated in updated }) }
            case "cache":
                let id = peerId(a[1])
                let kind = a[2] as! String
                let status = (a[3] as? [String: Any]).map(settings)
                let data: CachedPeerData
                switch kind {
                case "user":
                    data = status.map { CachedUserData().withUpdatedPeerStatusSettings($0) } ?? CachedUserData()
                case "group":
                    data = status.map { CachedGroupData().withUpdatedPeerStatusSettings($0) } ?? CachedGroupData()
                case "channel":
                    data = status.map { CachedChannelData().withUpdatedPeerStatusSettings($0) } ?? CachedChannelData()
                default:
                    data = CachedSecretChatData(peerStatusSettings: status)
                }
                try write { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in data }) }
            case "read":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { describe($0.getPeerCachedData(peerId: id)) }))
            case "report":
                trace.append(try events(engine.peers.reportPeer(peerId: peerId(a[1]))) { _ in "value" })
            case "startBotReport":
                reporting = engine.peers.reportBotInvitationSpam(botPeerId: peerId(a[1])).start(next: { value in
                    _ = reported.modify { $0 + [value] }
                }, completed: {
                    finished.fulfill()
                })
            case "open":
                gated = false
                gate.leave()
            case "finishBotReport":
                guard XCTWaiter.wait(for: [finished], timeout: 25) == .completed else {
                    throw CocoaError(.featureUnsupported)
                }
                trace.append(reported.with { $0 })
            case "notSpam":
                let disposable = engine.peers.reportPeerNotSpam(peerId: peerId(a[1])).start()
                try sent("users.getFullUser", Int(int(a[2])))
                disposable.dispose()
            case "sent":
                try sent(a[1] as! String, Int(int(a[2])))
            case "botUsername":
                trace.append(try events(_internal_checkBotUsername(account: account, username: a[1] as! String)) { value in
                    switch value {
                    case .available: return "available"
                    case .invalid: return "invalid"
                    case .taken: return "taken"
                    case .purchaseAvailable: return "purchase"
                    case .suffixNotAllowed: return "suffix"
                    case .premiumRequired: return "premium"
                    case let .suffixLimitExceeded(limit): return ["limit", opt(limit)] as [Any]
                    }
                })
            default:
                trace.append(pure(a))
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
