#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeAiNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeAiInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeAiBool(_ value: Any?) -> Bool {
    (value as! NSNumber).boolValue
}

private func msgfacadeAiPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeAiInt(value))
}

private func msgfacadeAiPeer(_ id: PeerId, _ kind: String) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if kind == "user" || kind == "bot" {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    var flags = TelegramChannelFlags()
    if kind == "monoforum" { flags.insert(.isMonoforum) }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeAiEnd<T, E>(_ signal: Signal<T, E>, wait: TimeInterval = 5.0, _ describe: @escaping (T) -> Any) -> [String: Any] {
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

private func msgfacadeAiNone<E>(_ signal: Signal<Never, E>, wait: TimeInterval = 5.0) -> [String: Any] {
    msgfacadeAiEnd(signal, wait: wait) { _ in NSNull() }
}

private func msgfacadeAiReference(_ value: Any?) -> TelegramComposeAIMessageMode.CloudStyle.Reference? {
    guard let value = value as? [Any] else { return nil }
    switch value[0] as! String {
    case "standard":
        return .standard(value[1] as! String)
    case "custom":
        return .custom(id: msgfacadeAiInt(value[1]), accessHash: msgfacadeAiInt(value[2]))
    default:
        return .slug(value[1] as! String)
    }
}

private func msgfacadeAiStyleReference(_ value: Any?) -> TelegramComposeAIMessageMode.StyleReference {
    if let reference = msgfacadeAiReference(value) {
        if let value = value as? [Any], value[0] as! String == "prompt" {
            return .prompt(value[1] as! String)
        }
        return .style(reference)
    }
    return .neutral
}

private func msgfacadeAiEntities(_ entities: [MessageTextEntity]) -> [Any] {
    entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] }
}

private func msgfacadeAiText(_ value: TextWithEntities) -> Any {
    [value.text, msgfacadeAiEntities(value.entities)] as [Any]
}

private func msgfacadeAiPage(_ text: String) -> InstantPage {
    InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
}

private func msgfacadeAiDescribe(_ page: InstantPage) -> Any {
    page.blocks.map { block -> Any in
        if case let .paragraph(text) = block, case let .plain(value) = text {
            return value
        }
        return String(describing: block)
    }
}

private func msgfacadeAiDescribe(_ message: ComposedRichMessage) -> Any {
    switch message {
    case let .rich(instantPage):
        return ["rich", msgfacadeAiDescribe(instantPage)] as [Any]
    case let .plain(text, entities):
        return ["plain", text, msgfacadeAiEntities(entities)] as [Any]
    case .empty:
        return ["empty"]
    }
}

private func msgfacadeAiDescribe(_ style: TelegramComposeAIMessageMode.CloudStyle) -> Any {
    switch style.content {
    case let .standard(value):
        return ["standard", value.type, value.title, msgfacadeAiNull(value.emojiFileId)] as [Any]
    case let .custom(value):
        return ["custom", value.isCreator, value.id, value.accessHash, value.slug, msgfacadeAiNull(value.emojiFileId), value.title, msgfacadeAiNull(value.prompt), msgfacadeAiNull(value.userCount), msgfacadeAiNull(value.authorId?.toInt64())] as [Any]
    }
}

private func msgfacadeAiStyle(_ fields: [String: Any]) -> TelegramComposeAIMessageMode.CloudStyle {
    if let type = fields["standard"] as? String {
        return .init(content: .standard(.init(type: type, title: fields["title"] as! String, emojiFileId: nil)))
    }
    return .init(content: .custom(msgfacadeAiCustom(fields)))
}

private func msgfacadeAiCustom(_ fields: [String: Any]) -> TelegramComposeAIMessageMode.CloudStyle.Custom {
    .init(isCreator: false, id: msgfacadeAiInt(fields["id"]), accessHash: msgfacadeAiInt(fields["hash"]), slug: "s", emojiFileId: nil, title: fields["title"] as! String, prompt: nil, userCount: nil, authorId: nil)
}

private func msgfacadeAiChatStyle(_ fields: [String: Any]) -> AiComposeChatStyle {
    var tone: AiComposeChatStyle.Tone?
    if let value = fields["standard"] as? String { tone = .standard(value) }
    return AiComposeChatStyle(tone: tone, toLanguage: fields["to"] as? String, emojify: msgfacadeAiBool(fields["emojify"]))
}

private func msgfacadeAiDescribe(_ style: AiComposeChatStyle?) -> Any {
    guard let style else { return NSNull() }
    return [msgfacadeAiNull(style.tone.map { String(describing: $0) }), msgfacadeAiNull(style.toLanguage), style.emojify, style.proofread] as [Any]
}

func observeLinkedMsgfacadeAi(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
            let id = msgfacadeAiPeerId(step[1])
            let kind = step[2] as! String
            _ = try host.first(account.postbox.transaction { transaction in
                transaction.updatePeersInternal([msgfacadeAiPeer(id, kind)], update: { _, updated in updated })
            })
        case "compose":
            let fields = step[1] as! [String: Any]
            let entities = (fields["bold"] as? [Int]).map { [MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold)] } ?? []
            trace.append(msgfacadeAiEnd(engine.messages.composeMessageWithAI(text: fields["text"] as! String, entities: entities, proofread: msgfacadeAiBool(fields["proofread"]), translateToLang: fields["to"] as? String, changeStyle: msgfacadeAiReference(fields["style"]), emojify: msgfacadeAiBool(fields["emojify"]))) { value in
                [value.0, msgfacadeAiEntities(value.1)] as [Any]
            })
        case "composeRich":
            let fields = step[1] as! [String: Any]
            trace.append(msgfacadeAiEnd(engine.messages.composeRichMessageWithAI(instantPage: (fields["page"] as? String).map(msgfacadeAiPage), proofread: msgfacadeAiBool(fields["proofread"]), translateToLang: fields["to"] as? String, changeStyle: msgfacadeAiReference(fields["style"]), customPrompt: fields["prompt"] as? String, emojify: msgfacadeAiBool(fields["emojify"]))) { msgfacadeAiDescribe($0) })
        case "composeAI":
            let textValue = step[1] as! [Any]
            let text: ComposedRichMessage
            switch textValue[0] as! String {
            case "plain":
                text = .plain(text: textValue[1] as! String, entities: [])
            case "rich":
                text = .rich(instantPage: msgfacadeAiPage(textValue[1] as! String))
            default:
                text = .empty
            }
            let modeValue = step[2] as! [Any]
            let mode: TelegramComposeAIMessageMode
            switch modeValue[0] as! String {
            case "translate":
                mode = .translate(toLanguage: modeValue[1] as! String, emojify: msgfacadeAiBool(modeValue[2]), style: msgfacadeAiStyleReference(modeValue[3]))
            case "stylize":
                mode = .stylize(emojify: msgfacadeAiBool(modeValue[1]), style: msgfacadeAiStyleReference(modeValue[2]))
            case "proofread":
                mode = .proofread
            default:
                mode = .generate(prompt: modeValue[1] as! String)
            }
            trace.append(msgfacadeAiEnd(engine.messages.composeAIMessage(text: text, mode: mode)) { value in
                [msgfacadeAiDescribe(value.text), value.diffRanges.map { [$0.lowerBound, $0.upperBound] }] as [Any]
            })
        case "cacheStyles":
            let styles = (step[1] as! [[String: Any]]).map(msgfacadeAiStyle)
            _ = try host.first(account.postbox.transaction { transaction in
                _internal_setCachedCloudAITextStyles(transaction: transaction, styles: CachedCloudAITextStyles(items: styles, hash: 5))
            })
        case "styles":
            trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                let value = _internal_cachedCloudAITextStyles(transaction: transaction)
                return [msgfacadeAiNull(value?.hash), (value?.items ?? []).map { msgfacadeAiDescribe($0) }] as [Any]
            }))
        case "createStyle":
            trace.append(msgfacadeAiEnd(engine.messages.createAITextStyle(displayAuthor: msgfacadeAiBool(step[1]), emojiFileId: msgfacadeAiInt(step[2]), title: step[3] as! String, prompt: step[4] as! String)) { msgfacadeAiDescribe($0) })
        case "editStyle":
            trace.append(msgfacadeAiEnd(engine.messages.editAITextStyle(id: msgfacadeAiInt(step[1]), accessHash: msgfacadeAiInt(step[2]), displayAuthor: msgfacadeAiBool(step[3]), emojiFileId: msgfacadeAiInt(step[4]), title: step[5] as! String, prompt: step[6] as! String)) { msgfacadeAiDescribe($0) })
        case "deleteStyle":
            trace.append(msgfacadeAiNone(engine.messages.deleteAITextStyle(id: msgfacadeAiInt(step[1]), accessHash: msgfacadeAiInt(step[2]))))
        case "unsaveStyle":
            trace.append(msgfacadeAiNone(engine.messages.unsaveAITextStyle(id: msgfacadeAiInt(step[1]), accessHash: msgfacadeAiInt(step[2]))))
        case "requestStyle":
            trace.append(msgfacadeAiEnd(engine.messages.requestAIMessageStyle(slug: step[1] as! String)) { value in
                msgfacadeAiNull(value.map { [msgfacadeAiDescribe($0.style), $0.initialPreview == nil] as [Any] })
            })
        case "installStyle":
            trace.append(msgfacadeAiNone(engine.messages.installAIMessageStyle(style: msgfacadeAiCustom(step[1] as! [String: Any]))))
        case "preview":
            trace.append(msgfacadeAiEnd(engine.messages.requestAIMessageStylePreview(reference: msgfacadeAiReference(step[1])!, index: Int(msgfacadeAiInt(step[2])))) { value in
                msgfacadeAiNull(value.map { [msgfacadeAiNull($0.index), msgfacadeAiDescribe($0.from), msgfacadeAiDescribe($0.to)] as [Any] })
            })
        case "exampleSlug":
            trace.append(msgfacadeAiEnd(engine.messages.getAIComposeToneExample(slug: step[1] as! String, num: Int32(msgfacadeAiInt(step[2])))) { value in
                msgfacadeAiNull(value.map { [msgfacadeAiText($0.from), msgfacadeAiText($0.to)] as [Any] })
            })
        case "example":
            trace.append(msgfacadeAiEnd(engine.messages.getAIComposeToneExample(reference: msgfacadeAiReference(step[1])!, num: Int32(msgfacadeAiInt(step[2])))) { value in
                msgfacadeAiNull(value.map { [msgfacadeAiText($0.from), msgfacadeAiText($0.to)] as [Any] })
            })
        case "setChatStyle":
            let style = (step[2] as? [String: Any]).map(msgfacadeAiChatStyle)
            trace.append(msgfacadeAiNone(engine.messages.setAiComposeChatStyle(peerId: msgfacadeAiPeerId(step[1]), style: style)))
        case "chatStyle":
            let id = msgfacadeAiPeerId(step[1])
            trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                msgfacadeAiDescribe(transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: id))?.get(AiComposeChatStyle.self))
            }))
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
