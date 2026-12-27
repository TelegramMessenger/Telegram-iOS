#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedTranslationFields = [String: Any]
private typealias LinkedComposeMode = TelegramComposeAIMessageMode

private func linkedTranslationField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedTranslationDecode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [value ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func linkedTranslationJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func linkedTranslationOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedTranslationText(_ text: String, _ entities: [MessageTextEntity]) throws -> LinkedTranslationFields {
    ["text": text, "entities": try linkedTranslationJSON(entities)]
}

private func linkedTranslationPage(_ paragraphs: [String]) -> InstantPage {
    InstantPage(blocks: paragraphs.map { .paragraph(.plain($0)) }, media: [:], isComplete: true, rtl: false, url: "", views: nil)
}

private func linkedTranslationPageValue(_ page: InstantPage) -> LinkedTranslationFields {
    let blocks: [LinkedTranslationFields] = page.blocks.map { block in
        if case let .paragraph(text) = block { return ["paragraph": text.plainText] }
        return ["block": String(describing: block)]
    }
    return ["blocks": blocks, "complete": page.isComplete, "rtl": page.rtl, "url": page.url, "views": linkedTranslationOptional(page.views)]
}

private func linkedTranslationComposed(_ message: ComposedRichMessage) throws -> LinkedTranslationFields {
    switch message {
    case .empty: return ["kind": "empty"]
    case let .plain(text, entities): return ["kind": "plain", "value": try linkedTranslationText(text, entities)]
    case let .rich(page): return ["kind": "rich", "value": linkedTranslationPageValue(page)]
    }
}

private func linkedTranslationValue<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, encode: (T) throws -> Any) throws -> LinkedTranslationFields {
    let result = try host.first(signal
    |> map { (Optional<T>.some($0), Optional<E>.none) }
    |> `catch` { error -> Signal<(T?, E?), NoError> in .single((nil, error)) })
    if let value = result.0 { return ["value": try encode(value)] }
    guard let error = result.1 else { throw CocoaError(.fileReadCorruptFile) }
    return ["error": String(describing: error)]
}

private func linkedTranslationTerminal<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase) throws -> LinkedTranslationFields {
    let failure = Atomic<String?>(value: nil)
    let completed = try host.terminal(signal |> mapError { error -> E in
        _ = failure.swap(String(describing: error))
        return error
    })
    return ["completed": completed, "error": linkedTranslationOptional(failure.with { $0 })]
}

private func linkedTranslationReply(_ value: Any?) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    let bytes: [UInt8] = try linkedTranslationField(value)
    return .value(Data(bytes))
}

private struct LinkedTranslationText: Decodable {
    let text: String
    let entities: [MessageTextEntity]
}

private struct LinkedTranslationId: Decodable {
    let peer: Int64
    let namespace: Int32
    let id: Int32

    var value: MessageId { MessageId(peerId: PeerId(peer), namespace: namespace, id: id) }
}

private struct LinkedTranslationAudio: Decodable {
    let id: Int64
    let text: String
    let pending: Bool
    let didRate: Bool

    var value: AudioTranscriptionMessageAttribute {
        AudioTranscriptionMessageAttribute(id: id, text: text, isPending: pending, didRate: didRate, error: nil)
    }
}

private struct LinkedTranslationPoll: Decodable {
    struct Option: Decodable {
        let text: String
        let entities: [MessageTextEntity]
        let opaque: [UInt8]

        var value: TelegramMediaPollOption {
            TelegramMediaPollOption(text: text, entities: entities, opaqueIdentifier: Data(opaque), date: nil, addedBy: nil)
        }
    }

    let namespace: Int32
    let id: Int64
    let title: LinkedTranslationText
    let options: [Option]
    let solution: LinkedTranslationText?
    let quiz: Bool
    let multiple: Bool

    var value: TelegramMediaPoll {
        TelegramMediaPoll(
            pollId: MediaId(namespace: namespace, id: id), publicity: .anonymous,
            kind: quiz ? .quiz(multipleAnswers: multiple) : .poll(multipleAnswers: multiple),
            text: title.text, textEntities: title.entities, options: options.map(\.value), correctAnswers: nil,
            results: TelegramMediaPollResults(voters: [], totalVoters: 0, recentVoters: [],
                solution: solution.map { .init(text: $0.text, entities: $0.entities) }, hasUnseenVotes: false, canViewStats: false),
            isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0
        )
    }
}

private struct LinkedTranslationStored: Decodable {
    let text: String
    let entities: [MessageTextEntity]
    let language: String
    let page: [String]?

    var value: TranslationMessageAttribute {
        TranslationMessageAttribute(text: text, entities: entities, toLang: language, instantPage: page.map(linkedTranslationPage))
    }
}

private struct LinkedTranslationRow: Decodable {
    let message: LinkedTranslationId
    let author: Int64?
    let text: String
    let timestamp: Int32
    let rich: [String]?
    let audio: LinkedTranslationAudio?
    let poll: LinkedTranslationPoll?
    let translations: [LinkedTranslationStored]

    var value: StoreMessage {
        var attributes: [MessageAttribute] = []
        if let rich { attributes.append(RichTextMessageAttribute(instantPage: linkedTranslationPage(rich), fullInstantPage: nil)) }
        if let audio { attributes.append(audio.value) }
        attributes.append(contentsOf: translations.map(\.value))
        let media: [Media] = poll.map { [$0.value] } ?? []
        return StoreMessage(id: message.value, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                            timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                            authorId: author.map { PeerId($0) }, text: text, attributes: attributes, media: media)
    }
}

private func linkedTranslationMessage(_ message: Message) throws -> LinkedTranslationFields {
    let rich = message.attributes.compactMap { $0 as? RichTextMessageAttribute }.first
    let audio = message.attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first
    let poll = message.media.compactMap { $0 as? TelegramMediaPoll }.first
    let translations = try message.attributes.compactMap { $0 as? TranslationMessageAttribute }.map { attribute -> LinkedTranslationFields in
        ["text": attribute.text, "entities": try linkedTranslationJSON(attribute.entities), "language": attribute.toLang,
         "page": linkedTranslationOptional(attribute.instantPage.map(linkedTranslationPageValue)),
         "options": try attribute.additional.map { try linkedTranslationText($0.text, $0.entities) },
         "solution": try linkedTranslationOptional(attribute.pollSolution.map { try linkedTranslationText($0.text, $0.entities) })]
    }
    return ["text": message.text, "timestamp": message.timestamp, "author": linkedTranslationOptional(message.author?.id.toInt64()),
            "rich": linkedTranslationOptional(rich.map { linkedTranslationPageValue($0.instantPage) }),
            "audio": linkedTranslationOptional(audio.map { ["id": $0.id, "text": $0.text, "pending": $0.isPending, "didRate": $0.didRate] as LinkedTranslationFields }),
            "poll": linkedTranslationOptional(poll.map { ["text": $0.text, "options": $0.options.map(\.text), "solution": linkedTranslationOptional($0.results.solution?.text)] as LinkedTranslationFields }),
            "translations": translations]
}

private struct LinkedTranslationReference: Decodable {
    enum Kind: String, Decodable { case standard, custom, slug }

    let kind: Kind
    let text: String?
    let id: Int64?
    let hash: Int64?

    func value() throws -> LinkedComposeMode.CloudStyle.Reference {
        switch kind {
        case .standard: return .standard(try linkedTranslationField(text))
        case .custom: return .custom(id: try linkedTranslationField(id), accessHash: try linkedTranslationField(hash))
        case .slug: return .slug(try linkedTranslationField(text))
        }
    }
}

private func linkedTranslationStyle(_ action: LinkedTranslationFields) throws -> LinkedComposeMode.CloudStyle.Reference? {
    try linkedTranslationDecode(LinkedTranslationReference?.self, action["reference"])?.value()
}

private func linkedTranslationMode(_ input: LinkedTranslationFields) throws -> LinkedComposeMode {
    let kind: String = try linkedTranslationField(input["kind"])
    let style: LinkedComposeMode.StyleReference
    if let reference = try linkedTranslationStyle(input) { style = .style(reference) }
    else if let prompt = input["prompt"] as? String { style = .prompt(prompt) }
    else { style = .neutral }
    switch kind {
    case "proofread": return .proofread
    case "translate": return .translate(toLanguage: try linkedTranslationField(input["language"]), emojify: try linkedTranslationField(input["emojify"]), style: style)
    case "stylize": return .stylize(emojify: try linkedTranslationField(input["emojify"]), style: style)
    case "generate": return .generate(prompt: try linkedTranslationField(input["prompt"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedTranslationTone(_ input: LinkedTranslationFields) throws -> TranslationTone {
    let name: String = try linkedTranslationField(input["tone"])
    guard let tone = TranslationTone(rawValue: name) else { throw CocoaError(.fileReadCorruptFile) }
    return tone
}

private func linkedTranslationPreview(_ value: AIMessageStylePreview) throws -> LinkedTranslationFields {
    ["index": linkedTranslationOptional(value.index), "from": try linkedTranslationComposed(value.from), "to": try linkedTranslationComposed(value.to)]
}

private func linkedTranslationAction(_ action: LinkedTranslationFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    let operation: String = try linkedTranslationField(action["op"])
    switch operation {
    case "route":
        let method: String = try linkedTranslationField(action["method"])
        let entries: [LinkedTranslationFields] = try linkedTranslationField(action["entries"])
        let routes = try Dictionary(uniqueKeysWithValues: entries.map { entry in
            let request: [UInt8] = try linkedTranslationField(entry["request"])
            return (Data(request), try linkedTranslationReply(entry["reply"]))
        })
        let fallback = try linkedTranslationReply(action["fallback"])
        engine.route(method) { routes[$0] ?? fallback }
        return NSNull()
    case "seedMessages":
        let rows = try linkedTranslationDecode([LinkedTranslationRow].self, action["rows"])
        return try host.terminal(account.postbox.transaction { $0.addMessages(rows.map(\.value), location: .UpperHistoryBlock) })
    case "messages":
        let ids = try linkedTranslationDecode([LinkedTranslationId].self, action["ids"]).map(\.value)
        let messages = try host.first(account.postbox.transaction { transaction in ids.map { transaction.getMessage($0) } })
        return try messages.map { try linkedTranslationOptional($0.map(linkedTranslationMessage)) }
    case "translate":
        let value = try linkedTranslationDecode(LinkedTranslationText.self, action["text"])
        let signal = _internal_translate(network: account.network, text: value.text, toLang: try linkedTranslationField(action["language"]),
                                         entities: value.entities, tone: try linkedTranslationTone(action))
        return try linkedTranslationValue(signal, host: host) { result in
            try linkedTranslationOptional(result.map { try linkedTranslationText($0.0, $0.1) })
        }
    case "translateBatch":
        let texts = try linkedTranslationDecode([LinkedTranslationText].self, action["texts"])
        let signal = _internal_translateTexts(network: account.network, texts: texts.map { ($0.text, $0.entities) },
                                              toLang: try linkedTranslationField(action["language"]), tone: try linkedTranslationTone(action))
        return try linkedTranslationValue(signal, host: host) { texts in try texts.map { try linkedTranslationText($0.0, $0.1) } }
    case "translateMessages":
        let ids = try linkedTranslationDecode([LinkedTranslationId].self, action["ids"]).map(\.value)
        let signal = _internal_translateMessages(account: account, messageIds: ids, fromLang: action["source"] as? String,
                     toLang: try linkedTranslationField(action["language"]), enableLocalIfPossible: try linkedTranslationField(action["local"]), tone: try linkedTranslationTone(action))
        return try linkedTranslationTerminal(signal, host: host)
    case "seedVisibility":
        let id: Int64 = try linkedTranslationField(action["peer"])
        let flags: Int32 = try linkedTranslationField(action["flags"])
        return try host.terminal(account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [PeerId(id)]) { _, current in
                ((current as? CachedUserData) ?? CachedUserData()).withUpdatedFlags(.init(rawValue: flags))
            }
        })
    case "visibility":
        let id: Int64 = try linkedTranslationField(action["peer"])
        return linkedTranslationOptional(try host.first(account.postbox.transaction { ($0.getPeerCachedData(peerId: PeerId(id)) as? CachedUserData)?.flags.rawValue }))
    case "hide":
        let id: Int64 = try linkedTranslationField(action["peer"])
        return try host.terminal(_internal_togglePeerMessagesTranslationHidden(account: account, peerId: PeerId(id), hidden: linkedTranslationField(action["hidden"])))
    case "compose":
        let mode = try linkedTranslationMode(linkedTranslationField(action["mode"]))
        let text: ComposedRichMessage
        if let paragraphs = action["page"] as? [String] { text = .rich(instantPage: linkedTranslationPage(paragraphs)) }
        else if let plain = try linkedTranslationDecode(LinkedTranslationText?.self, action["text"]) { text = .plain(text: plain.text, entities: plain.entities) }
        else { text = .empty }
        return try linkedTranslationValue(_internal_composeAIMessage(account: account, text: text, mode: mode), host: host) { result in
            ["text": try linkedTranslationComposed(result.text), "diff": result.diffRanges.map { [$0.lowerBound, $0.upperBound] }] as LinkedTranslationFields
        }
    case "composePlain":
        let text = try linkedTranslationDecode(LinkedTranslationText.self, action["text"])
        let signal = _internal_composeMessageWithAI(account: account, text: text.text, entities: text.entities,
                     proofread: try linkedTranslationField(action["proofread"]), translateToLang: action["language"] as? String,
                     changeStyle: try linkedTranslationStyle(action), emojify: try linkedTranslationField(action["emojify"]))
        return try linkedTranslationValue(signal, host: host) { try linkedTranslationText($0.0, $0.1) }
    case "composeRich":
        let page = (action["page"] as? [String]).map(linkedTranslationPage)
        let signal = _internal_composeRichMessageWithAI(account: account, instantPage: page,
                     proofread: try linkedTranslationField(action["proofread"]), translateToLang: action["language"] as? String,
                     changeStyle: try linkedTranslationStyle(action), customPrompt: action["prompt"] as? String, emojify: try linkedTranslationField(action["emojify"]))
        return try linkedTranslationValue(signal, host: host, encode: linkedTranslationPageValue)
    case "styleCache":
        return try linkedTranslationJSON(host.first(_internal_cachedCloudAITextStyles(postbox: account.postbox)))
    case "seedStyleCache":
        let cache = try linkedTranslationDecode(CachedCloudAITextStyles.self, action["cache"])
        return try host.terminal(account.postbox.transaction { _internal_setCachedCloudAITextStyles(transaction: $0, styles: cache) })
    case "refreshStyles":
        switch try host.first(synchronizeCloudAITextStylesOnce(postbox: account.postbox, network: account.network, sendsHash: linkedTranslationField(action["sendsHash"]))) {
        case let .answered(nextMillis): return ["answered", linkedTranslationOptional(nextMillis)] as [Any]
        case .refused: return ["refused"]
        case .failed: return ["failed"]
        }
    case "lookupStyle":
        let value = try host.first(_internal_requestAIMessageStyle(account: account, slug: linkedTranslationField(action["slug"])))
        return try linkedTranslationOptional(value.map { result -> LinkedTranslationFields in
            ["style": try linkedTranslationJSON(result.style), "preview": try linkedTranslationOptional(result.initialPreview.map(linkedTranslationPreview))]
        })
    case "createStyle":
        let signal = _internal_createAITextStyle(account: account, displayAuthor: try linkedTranslationField(action["displayAuthor"]), emojiFileId: try linkedTranslationField(action["emoji"]),
                                                 title: try linkedTranslationField(action["title"]), prompt: try linkedTranslationField(action["prompt"]))
        return try linkedTranslationValue(signal, host: host, encode: linkedTranslationJSON)
    case "editStyle":
        let signal = _internal_editAITextStyle(account: account, id: try linkedTranslationField(action["id"]), accessHash: try linkedTranslationField(action["hash"]),
             displayAuthor: try linkedTranslationField(action["displayAuthor"]), emojiFileId: try linkedTranslationField(action["emoji"]),
             title: try linkedTranslationField(action["title"]), prompt: try linkedTranslationField(action["prompt"]))
        return try linkedTranslationValue(signal, host: host, encode: linkedTranslationJSON)
    case "installStyle":
        let style = try linkedTranslationDecode(LinkedComposeMode.CloudStyle.Custom.self, action["style"])
        return try linkedTranslationTerminal(_internal_installAIMessageStyle(account: account, style: style), host: host)
    case "unsaveStyle":
        return try linkedTranslationTerminal(_internal_unsaveAITextStyle(account: account, id: linkedTranslationField(action["id"]), accessHash: linkedTranslationField(action["hash"])), host: host)
    case "deleteStyle":
        return try linkedTranslationTerminal(_internal_deleteAITextStyle(account: account, id: linkedTranslationField(action["id"]), accessHash: linkedTranslationField(action["hash"])), host: host)
    case "previewStyle":
        let reference = try linkedTranslationDecode(LinkedTranslationReference.self, action["reference"]).value()
        let preview = try host.first(_internal_requestAIMessageStylePreview(account: account, reference: reference, index: linkedTranslationField(action["index"])))
        return try linkedTranslationOptional(preview.map(linkedTranslationPreview))
    case "toneExample":
        let index: Int32 = try linkedTranslationField(action["index"])
        let example: TelegramAIComposeToneExample?
        if let slug = action["slug"] as? String {
            example = try host.first(_internal_getAIComposeToneExample(network: account.network, slug: slug, num: index))
        } else {
            let reference = try linkedTranslationDecode(LinkedTranslationReference.self, action["reference"]).value()
            example = try host.first(_internal_getAIComposeToneExample(network: account.network, tone: reference, num: index))
        }
        return try linkedTranslationOptional(example.map { value -> LinkedTranslationFields in
            ["from": try linkedTranslationText(value.from.text, value.from.entities), "to": try linkedTranslationText(value.to.text, value.to.entities)]
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedTranslations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let users: [Int64] = try linkedTranslationField(input["users"])
    let replies: [String: [Any]] = try linkedTranslationField(input["replies"])
    let actions: [LinkedTranslationFields] = try linkedTranslationField(input["actions"])
    let methods: [String] = try linkedTranslationField(input["methods"])
    var result: LinkedTranslationFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        for (method, values) in replies { engine.enqueue(method, try values.map { try linkedTranslationReply($0) }) }
        result["trace"] = try actions.map { try linkedTranslationAction($0, account: account, engine: engine, host: host) }
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
