#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeBotsNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeBotsInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeBotsBool(_ value: Any?) -> Bool {
    (value as! NSNumber).boolValue
}

private func msgfacadeBotsPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeBotsInt(value))
}

private func msgfacadeBotsPeer(_ id: PeerId, _ kind: String) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if kind == "user" || kind == "bot" {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    var flags = TelegramChannelFlags()
    if kind == "monoforum" { flags.insert(.isMonoforum) }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeBotsEnd<T, E>(_ signal: Signal<T, E>, wait: TimeInterval = 5.0, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: wait)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

private func msgfacadeBotsNone<E>(_ signal: Signal<Never, E>, wait: TimeInterval = 5.0) -> [String: Any] {
    msgfacadeBotsEnd(signal, wait: wait) { _ in NSNull() }
}

private func msgfacadeBotsWebView(_ result: RequestWebViewResult) -> Any {
    [result.flags.rawValue, msgfacadeBotsNull(result.queryId), result.url, result.keepAliveSignal != nil] as [Any]
}

private func msgfacadeBotsAttach(_ bot: AttachMenuBot) -> Any {
    [bot.peer.id.toInt64(), bot.shortName, bot.icons.count, bot.peerTypes.rawValue, bot.flags.rawValue] as [Any]
}

private func msgfacadeBotsApp(_ app: BotApp) -> Any {
    [app.id, app.accessHash, app.shortName, app.title, app.description, app.photo != nil, app.document != nil, app.flags.rawValue, app.hash] as [Any]
}

private func msgfacadeBotsTheme(_ value: Any?) -> [String: Any]? {
    (value as? String).map { ["bg_color": $0] }
}

private func msgfacadeBotsSource(_ value: Any?) -> RequestSimpleWebViewSource {
    if let value = value as? [Any] {
        return .inline(startParam: value[0] as? String)
    }
    return (value as? String) == "settings" ? .settings : .generic
}

private func msgfacadeBotsOptional(_ value: Any?) -> Any? {
    value is NSNull ? nil : value
}

func observeLinkedMsgfacadeBots(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        for (method, values) in input["replies"] as! [String: [Any]] {
            scripted.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let engine = TelegramEngine(account: account)
    for step in input["steps"] as! [[Any]] {
        let op = step[0] as! String
        switch op {
        case "peer":
            let id = msgfacadeBotsPeerId(step[1])
            let kind = step[2] as! String
            _ = try host.first(account.postbox.transaction { transaction in
                transaction.updatePeersInternal([msgfacadeBotsPeer(id, kind)], update: { _, updated in updated })
            })
        case "webView":
            let reply = msgfacadeBotsOptional(step[7]).map { MessageId(peerId: msgfacadeBotsPeerId(step[1]), namespace: Namespaces.Message.Cloud, id: Int32(msgfacadeBotsInt($0))) }
            trace.append(msgfacadeBotsEnd(engine.messages.requestWebView(peerId: msgfacadeBotsPeerId(step[1]), botId: msgfacadeBotsPeerId(step[2]), url: step[3] as? String, payload: step[4] as? String, themeParams: msgfacadeBotsTheme(step[5]), fromMenu: msgfacadeBotsBool(step[6]), replyToMessageId: reply, threadId: msgfacadeBotsOptional(step[8]).map(msgfacadeBotsInt))) { msgfacadeBotsWebView($0) })
        case "simpleWebView":
            trace.append(msgfacadeBotsEnd(engine.messages.requestSimpleWebView(botId: msgfacadeBotsPeerId(step[1]), url: step[2] as? String, source: msgfacadeBotsSource(step[3]), themeParams: msgfacadeBotsTheme(step[4]))) { msgfacadeBotsWebView($0) })
        case "mainWebView":
            trace.append(msgfacadeBotsEnd(engine.messages.requestMainWebView(peerId: msgfacadeBotsPeerId(step[1]), botId: msgfacadeBotsPeerId(step[2]), source: msgfacadeBotsSource(step[3]), themeParams: msgfacadeBotsTheme(step[4]), compact: msgfacadeBotsBool(step[5]), fullscreen: msgfacadeBotsBool(step[6]))) { msgfacadeBotsWebView($0) })
        case "joinWebView":
            trace.append(msgfacadeBotsEnd(engine.messages.requestChatJoinWebView(queryId: msgfacadeBotsInt(step[1]), themeParams: msgfacadeBotsTheme(step[2]))) { msgfacadeBotsWebView($0) })
        case "appWebView":
            let value = step[2] as! [Any]
            let reference: BotAppReference = value[0] as! String == "id" ? .id(id: msgfacadeBotsInt(value[1]), accessHash: msgfacadeBotsInt(value[2])) : .shortName(peerId: msgfacadeBotsPeerId(value[1]), shortName: value[2] as! String)
            trace.append(msgfacadeBotsEnd(engine.messages.requestAppWebView(peerId: msgfacadeBotsPeerId(step[1]), appReference: reference, payload: step[3] as? String, themeParams: msgfacadeBotsTheme(step[4]), compact: msgfacadeBotsBool(step[5]), fullscreen: msgfacadeBotsBool(step[6]), allowWrite: msgfacadeBotsBool(step[7]))) { msgfacadeBotsWebView($0) })
        case "webViewData":
            trace.append(msgfacadeBotsNone(engine.messages.sendWebViewData(botId: msgfacadeBotsPeerId(step[1]), buttonText: step[2] as! String, data: step[3] as! String)))
        case "canSend":
            trace.append(msgfacadeBotsEnd(engine.messages.canBotSendMessages(botId: msgfacadeBotsPeerId(step[1]))) { $0 })
        case "allowSend":
            trace.append(msgfacadeBotsNone(engine.messages.allowBotSendMessages(botId: msgfacadeBotsPeerId(step[1])), wait: TimeInterval(msgfacadeBotsInt(step[2]))))
        case "customMethod":
            trace.append(msgfacadeBotsEnd(engine.messages.invokeBotCustomMethod(botId: msgfacadeBotsPeerId(step[1]), method: step[2] as! String, params: step[3] as! String)) { $0 })
        case "cacheBots":
            let bots = (step[1] as! [[Any]]).map { value in
                AttachMenuBots.Bot(peerId: msgfacadeBotsPeerId(value[0]), name: value[1] as! String, icons: [:], peerTypes: AttachMenuBots.Bot.PeerFlags(rawValue: UInt32(msgfacadeBotsInt(value[2]))), flags: AttachMenuBots.Bot.Flags(rawValue: Int32(msgfacadeBotsInt(value[3]))))
            }
            _ = try host.first(account.postbox.transaction { transaction in
                setCachedAttachMenuBots(transaction: transaction, attachMenuBots: AttachMenuBots(hash: 9, bots: bots))
            })
        case "attachBots":
            trace.append(try host.first(engine.messages.attachMenuBots()).map { msgfacadeBotsAttach($0) })
        case "attachUpdates":
            trace.append(try host.first(engine.messages.attachMenuBotsUpdates()).map { msgfacadeBotsAttach($0) })
        case "addBot":
            trace.append(msgfacadeBotsEnd(engine.messages.addBotToAttachMenu(botId: msgfacadeBotsPeerId(step[1]), allowWrite: msgfacadeBotsBool(step[2]))) { $0 })
        case "removeBot":
            trace.append(msgfacadeBotsEnd(engine.messages.removeBotFromAttachMenu(botId: msgfacadeBotsPeerId(step[1]))) { $0 })
        case "acceptDisclaimer":
            trace.append(msgfacadeBotsNone(engine.messages.acceptAttachMenuBotDisclaimer(botId: msgfacadeBotsPeerId(step[1]))))
        case "attachBot":
            trace.append(msgfacadeBotsEnd(engine.messages.getAttachMenuBot(botId: msgfacadeBotsPeerId(step[1]), cached: msgfacadeBotsBool(step[2]))) { msgfacadeBotsAttach($0) })
        case "refreshBots":
            engine.messages.refreshAttachMenuBots()
        case "awaitBots":
            let count = Int(msgfacadeBotsInt(step[1]))
            trace.append(try host.first(engine.messages.attachMenuBotsUpdates() |> filter { $0.count == count } |> take(1)).map { msgfacadeBotsAttach($0) })
        case "awaitRequest":
            let deadline = Date().addingTimeInterval(10.0)
            while scripted.payloads(step[1] as! String).count < Int(msgfacadeBotsInt(step[2])) && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
        case "botApp":
            trace.append(msgfacadeBotsEnd(engine.messages.getBotApp(botId: msgfacadeBotsPeerId(step[1]), shortName: step[2] as! String)) { msgfacadeBotsApp($0) })
        default:
            fatalError(op)
        }
    }
        for method in input["methods"] as! [String] {
            payloads[method] = scripted.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
