#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func linkedEncodedReaction(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedSummary(_ value: SummarizationMessageAttribute.Summary?) -> Any {
    value.map { linkedEncodedReaction($0) as Any } ?? NSNull()
}

private func linkedProbed<T>(_ codec: LinkedCodec, _ body: @escaping (T, [String: Any]) -> Any) -> LinkedCodec {
    var copy = codec
    copy.probe = { value, input in body(value as! T, input) }
    return copy
}

private func linkedReactionCodecs() -> [String: LinkedCodec] {
    [
        "reaction": linkedProbed(linkedPostbox(MessageReaction.Reaction.self)) { (value: MessageReaction.Reaction, input) in
            let others = (input["against"] as? [String] ?? []).map { MessageReaction.Reaction(decoder: linkedDecoder(linkedData($0))) }
            let tag = ReactionsMessageAttribute.messageTag(reaction: value)
            return [
                "less": others.map { [value < $0, $0 < value] },
                "tag": linkedHex(tag.makeData()),
                "fromTag": linkedDump(ReactionsMessageAttribute.reactionFromMessageTag(tag: tag) as Any)
            ] as [String: Any]
        },
        "reactionCodable": linkedCodable(MessageReaction.Reaction.self),
        "count": linkedProbed(linkedPostbox(MessageReaction.self)) { (value: MessageReaction, _) in
            value.isSelected
        },
        "countCodable": linkedCodable(MessageReaction.self),
        "attribute": linkedProbed(linkedPostbox(ReactionsMessageAttribute.self)) { (value: ReactionsMessageAttribute, _) in
            [
                "peers": linkedDump(value.associatedPeerIds),
                "media": linkedDump(value.associatedMediaIds),
                "unseen": value.hasUnseen,
                "seen": linkedEncodedReaction(value.withAllSeen())
            ] as [String: Any]
        },
        "pending": linkedProbed(linkedPostbox(PendingReactionsMessageAttribute.self)) { (value: PendingReactionsMessageAttribute, _) in
            [
                "peers": linkedDump(value.associatedPeerIds),
                "media": linkedDump(value.associatedMediaIds)
            ]
        },
        "pendingStars": linkedProbed(linkedPostbox(PendingStarsReactionsMessageAttribute.self)) { (value: PendingStarsReactionsMessageAttribute, _) in
            linkedDump(value.associatedPeerIds)
        },
        "factCheck": linkedPostbox(FactCheckMessageAttribute.self),
        "summary": linkedProbed(linkedPostbox(SummarizationMessageAttribute.self)) { (value: SummarizationMessageAttribute, _) in
            [nil, "de", "fr"].map { linkedSummary(value.summaryForLang($0)) }
        },
        "translation": linkedPostbox(TranslationMessageAttribute.self),
        "richText": linkedProbed(linkedPostbox(RichTextMessageAttribute.self)) { (value: RichTextMessageAttribute, _) in
            [
                "peers": linkedDump(value.associatedPeerIds),
                "media": linkedDump(value.associatedMediaIds)
            ]
        }
    ]
}

private func linkedRichMessage(_ hex: String, _ users: [NSNumber]) -> Any {
    guard let message = Api.parse(Buffer(data: linkedData(hex))) as? Api.RichMessage else {
        return NSNull()
    }
    let attribute = RichTextMessageAttribute(apiRichMessage: message)
    let draft = RichTextMessageAttribute.parseStreamingDraft(message)
    let inputUsers = users.map { Api.InputUser.inputUser(.init(userId: $0.int64Value, accessHash: 7)) }
    let buffer = Buffer()
    Api.serializeObject(attribute.apiInputRichMessage(users: inputUsers), buffer: buffer, boxed: true)
    return [
        "attribute": linkedEncodedReaction(attribute),
        "draft": linkedEncodedReaction(draft.0),
        "groups": linkedDump(draft.1),
        "input": linkedHex(buffer.makeData())
    ]
}

func observeLinkedCodecReactionAttributes(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let message = input["richMessage"] as? String {
        return linkedRichMessage(message, input["users"] as? [NSNumber] ?? [])
    }
    if let tag = input["tag"] as? String {
        let buffer = MemoryBuffer(data: linkedData(tag))
        return linkedDump(ReactionsMessageAttribute.reactionFromMessageTag(tag: buffer) as Any)
    }
    return try linkedCodecRun(input, linkedReactionCodecs())
}
#endif
