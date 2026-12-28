public struct PeerId: Equatable {
    public typealias Id = Int64
    let packed: Int64
    init(_ packed: Int64) { self.packed = packed }
    init(namespace: Int32, id: Int64) { self.packed = id }
    func toInt64() -> Int64 { packed }
}

extension Int64 {
    static func _internalFromInt64Value(_ value: Int64) -> Int64 { value }
}

enum Namespaces {
    enum Peer { static let CloudUser: Int32 = 0 }
}

public struct StickerPackReference: Codable, Equatable {
    init(decoder: PostboxDecoder) {}
}

public protocol PostboxCoding {}

public struct PostboxDecoder {
    let fields: [String: Any]
    func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 { fields[key] as? Int32 ?? fallback }
    func decodeInt64ForKey(_ key: String, orElse fallback: Int64) -> Int64 { fields[key] as? Int64 ?? fallback }
    func decodeBoolForKey(_ key: String, orElse fallback: Bool) -> Bool { fields[key] as? Bool ?? fallback }
    func decodeStringForKey(_ key: String, orElse fallback: String) -> String { fields[key] as? String ?? fallback }
    func decodeOptionalStringForKey(_ key: String) -> String? { fields[key] as? String }
    func decodeOptionalInt32ForKey(_ key: String) -> Int32? { fields[key] as? Int32 }
    func decodeObjectForKey(_ key: String, decoder: (PostboxDecoder) -> Any) -> Any? {
        (fields[key] as? [String: Any]).map { decoder(PostboxDecoder(fields: $0)) }
    }
}

public final class PostboxEncoder {
    var fields: [String: Any] = [:]
    func encodeInt32(_ value: Int32, forKey key: String) { fields[key] = value }
    func encodeInt64(_ value: Int64, forKey key: String) { fields[key] = String(value) }
    func encodeBool(_ value: Bool, forKey key: String) { fields[key] = value }
    func encodeString(_ value: String, forKey key: String) { fields[key] = value }
    func encodeObject(_ value: StickerPackReference, forKey key: String) { fields[key] = [:] as [String: Any] }
    func encodeNil(forKey key: String) { fields[key] = NSNull() }
}

struct TextEntitiesMessageAttribute {
    let entities: [MessageTextEntity]
}

private struct Entities { let entities: [Api.MessageEntity] }
private struct ComposeReply {
    enum Text { case textWithEntities(Entities) }
    let diffText: Text?
}

struct WireEntity: Decodable {
    let kind: String
    let offset: Int32
    let length: Int32
    let flags: Int32?
    let string: String?
    let id: String?
    let date: Int32?

    var api: Api.MessageEntity {
        switch kind {
        case "mention": return .messageEntityMention(self)
        case "hashtag": return .messageEntityHashtag(self)
        case "command": return .messageEntityBotCommand(self)
        case "url": return .messageEntityUrl(self)
        case "email": return .messageEntityEmail(self)
        case "bold": return .messageEntityBold(self)
        case "italic": return .messageEntityItalic(self)
        case "code": return .messageEntityCode(self)
        case "pre": return .messageEntityPre(LanguageEntity(offset: offset, length: length, language: string!))
        case "text-url": return .messageEntityTextUrl(URLEntity(offset: offset, length: length, url: string!))
        case "mention-name": return .messageEntityMentionName(PeerEntity(offset: offset, length: length, userId: Int64(id!)!))
        case "phone": return .messageEntityPhone(self)
        case "cashtag": return .messageEntityCashtag(self)
        case "underline": return .messageEntityUnderline(self)
        case "strike": return .messageEntityStrike(self)
        case "blockquote": return .messageEntityBlockquote(FlaggedEntity(offset: offset, length: length, flags: flags!))
        case "bank-card": return .messageEntityBankCard(self)
        case "ton": return .messageEntityTonAddress(self)
        case "spoiler": return .messageEntitySpoiler(self)
        case "emoji": return .messageEntityCustomEmoji(EmojiEntity(offset: offset, length: length, documentId: Int64(id!)!))
        case "formatted-date": return .messageEntityFormattedDate(FormattedDateEntity(offset: offset, length: length, flags: flags!, date: date!))
        case "diff-delete": return .messageEntityDiffDelete
        case "diff-insert": return .messageEntityDiffInsert(self)
        case "diff-replace": return .messageEntityDiffReplace(self)
        case "input-mention-name": return .inputMessageEntityMentionName
        case "unknown": return .messageEntityUnknown
        default: preconditionFailure("Unknown entity input")
        }
    }
}

struct Api {
    enum MessageEntity {
        case messageEntityUnknown, inputMessageEntityMentionName
        case messageEntityMention(WireEntity), messageEntityHashtag(WireEntity), messageEntityBotCommand(WireEntity)
        case messageEntityUrl(WireEntity), messageEntityEmail(WireEntity), messageEntityBold(WireEntity)
        case messageEntityItalic(WireEntity), messageEntityCode(WireEntity)
        case messageEntityPre(LanguageEntity), messageEntityTextUrl(URLEntity), messageEntityMentionName(PeerEntity)
        case messageEntityPhone(WireEntity), messageEntityCashtag(WireEntity), messageEntityUnderline(WireEntity)
        case messageEntityStrike(WireEntity), messageEntityBlockquote(FlaggedEntity), messageEntityBankCard(WireEntity)
        case messageEntityTonAddress(WireEntity), messageEntitySpoiler(WireEntity), messageEntityCustomEmoji(EmojiEntity)
        case messageEntityFormattedDate(FormattedDateEntity)
        case messageEntityDiffDelete, messageEntityDiffInsert(WireEntity), messageEntityDiffReplace(WireEntity)
    }
}

struct LanguageEntity { let offset: Int32; let length: Int32; let language: String }
struct URLEntity { let offset: Int32; let length: Int32; let url: String }
struct PeerEntity { let offset: Int32; let length: Int32; let userId: Int64 }
struct FlaggedEntity { let offset: Int32; let length: Int32; let flags: Int32 }
struct EmojiEntity { let offset: Int32; let length: Int32; let documentId: Int64 }
struct FormattedDateEntity { let offset: Int32; let length: Int32; let flags: Int32; let date: Int32 }

enum SecretApi46 {
    enum MessageEntity {
        case messageEntityMention(Int32, Int32)
        case messageEntityHashtag(Int32, Int32)
        case messageEntityBotCommand(Int32, Int32)
        case messageEntityUrl(Int32, Int32)
        case messageEntityEmail(Int32, Int32)
        case messageEntityBold(Int32, Int32)
        case messageEntityItalic(Int32, Int32)
        case messageEntityCode(Int32, Int32)
        case messageEntityPre(Int32, Int32, String)
        case messageEntityTextUrl(Int32, Int32, String)
        case messageEntityUnknown(Int32, Int32)
    }
}

extension WireEntity {
    var secret46: SecretApi46.MessageEntity {
        switch kind {
        case "mention": return .messageEntityMention(offset, length)
        case "hashtag": return .messageEntityHashtag(offset, length)
        case "command": return .messageEntityBotCommand(offset, length)
        case "url": return .messageEntityUrl(offset, length)
        case "email": return .messageEntityEmail(offset, length)
        case "bold": return .messageEntityBold(offset, length)
        case "italic": return .messageEntityItalic(offset, length)
        case "code": return .messageEntityCode(offset, length)
        case "pre": return .messageEntityPre(offset, length, string!)
        case "text-url": return .messageEntityTextUrl(offset, length, string!)
        case "unknown": return .messageEntityUnknown(offset, length)
        default: preconditionFailure("Unknown entity input for layer")
        }
    }
}

enum SecretApi73 {
    enum MessageEntity {
        case messageEntityMention(Int32, Int32)
        case messageEntityHashtag(Int32, Int32)
        case messageEntityBotCommand(Int32, Int32)
        case messageEntityUrl(Int32, Int32)
        case messageEntityEmail(Int32, Int32)
        case messageEntityBold(Int32, Int32)
        case messageEntityItalic(Int32, Int32)
        case messageEntityCode(Int32, Int32)
        case messageEntityPre(Int32, Int32, String)
        case messageEntityTextUrl(Int32, Int32, String)
        case messageEntityUnknown(Int32, Int32)
    }
}

extension WireEntity {
    var secret73: SecretApi73.MessageEntity {
        switch kind {
        case "mention": return .messageEntityMention(offset, length)
        case "hashtag": return .messageEntityHashtag(offset, length)
        case "command": return .messageEntityBotCommand(offset, length)
        case "url": return .messageEntityUrl(offset, length)
        case "email": return .messageEntityEmail(offset, length)
        case "bold": return .messageEntityBold(offset, length)
        case "italic": return .messageEntityItalic(offset, length)
        case "code": return .messageEntityCode(offset, length)
        case "pre": return .messageEntityPre(offset, length, string!)
        case "text-url": return .messageEntityTextUrl(offset, length, string!)
        case "unknown": return .messageEntityUnknown(offset, length)
        default: preconditionFailure("Unknown entity input for layer")
        }
    }
}

enum SecretApi101 {
    enum MessageEntity {
        case messageEntityMention(Int32, Int32)
        case messageEntityHashtag(Int32, Int32)
        case messageEntityBotCommand(Int32, Int32)
        case messageEntityUrl(Int32, Int32)
        case messageEntityEmail(Int32, Int32)
        case messageEntityBold(Int32, Int32)
        case messageEntityItalic(Int32, Int32)
        case messageEntityCode(Int32, Int32)
        case messageEntityPre(Int32, Int32, String)
        case messageEntityTextUrl(Int32, Int32, String)
        case messageEntityUnknown(Int32, Int32)
        case messageEntityStrike(Int32, Int32)
        case messageEntityUnderline(Int32, Int32)
        case messageEntityBlockquote(Int32, Int32)
    }
}

extension WireEntity {
    var secret101: SecretApi101.MessageEntity {
        switch kind {
        case "mention": return .messageEntityMention(offset, length)
        case "hashtag": return .messageEntityHashtag(offset, length)
        case "command": return .messageEntityBotCommand(offset, length)
        case "url": return .messageEntityUrl(offset, length)
        case "email": return .messageEntityEmail(offset, length)
        case "bold": return .messageEntityBold(offset, length)
        case "italic": return .messageEntityItalic(offset, length)
        case "code": return .messageEntityCode(offset, length)
        case "pre": return .messageEntityPre(offset, length, string!)
        case "text-url": return .messageEntityTextUrl(offset, length, string!)
        case "unknown": return .messageEntityUnknown(offset, length)
        case "strike": return .messageEntityStrike(offset, length)
        case "underline": return .messageEntityUnderline(offset, length)
        case "blockquote": return .messageEntityBlockquote(offset, length)
        default: preconditionFailure("Unknown entity input for layer")
        }
    }
}

enum SecretApi144 {
    enum MessageEntity {
        case messageEntityMention(Int32, Int32)
        case messageEntityHashtag(Int32, Int32)
        case messageEntityBotCommand(Int32, Int32)
        case messageEntityUrl(Int32, Int32)
        case messageEntityEmail(Int32, Int32)
        case messageEntityBold(Int32, Int32)
        case messageEntityItalic(Int32, Int32)
        case messageEntityCode(Int32, Int32)
        case messageEntityPre(Int32, Int32, String)
        case messageEntityTextUrl(Int32, Int32, String)
        case messageEntityUnknown(Int32, Int32)
        case messageEntityStrike(Int32, Int32)
        case messageEntityUnderline(Int32, Int32)
        case messageEntityBlockquote(Int32, Int32)
        case messageEntitySpoiler(Int32, Int32)
        case messageEntityCustomEmoji(Int32, Int32, Int64)
    }
}

extension WireEntity {
    var secret144: SecretApi144.MessageEntity {
        switch kind {
        case "mention": return .messageEntityMention(offset, length)
        case "hashtag": return .messageEntityHashtag(offset, length)
        case "command": return .messageEntityBotCommand(offset, length)
        case "url": return .messageEntityUrl(offset, length)
        case "email": return .messageEntityEmail(offset, length)
        case "bold": return .messageEntityBold(offset, length)
        case "italic": return .messageEntityItalic(offset, length)
        case "code": return .messageEntityCode(offset, length)
        case "pre": return .messageEntityPre(offset, length, string!)
        case "text-url": return .messageEntityTextUrl(offset, length, string!)
        case "unknown": return .messageEntityUnknown(offset, length)
        case "strike": return .messageEntityStrike(offset, length)
        case "underline": return .messageEntityUnderline(offset, length)
        case "blockquote": return .messageEntityBlockquote(offset, length)
        case "spoiler": return .messageEntitySpoiler(offset, length)
        case "emoji": return .messageEntityCustomEmoji(offset, length, Int64(id!)!)
        default: preconditionFailure("Unknown entity input for layer")
        }
    }
}

private func bounds(_ range: Range<Int>) -> [Int] { [range.lowerBound, range.upperBound] }

private func observe(_ entities: [MessageTextEntity]) -> [[String: Any]] {
    entities.map { entity in
        let encoder = PostboxEncoder()
        entity.encode(encoder)
        return encoder.fields
    }
}

func run(_ input: [String: Any]) -> Any {
    switch input["op"] as! String {
    case "wire-range":
        return bounds(MessageTextEntity.wireRange(input["offset"] as! Int32, input["length"] as! Int32))
    case "postbox":
        let decoder = PostboxDecoder(fields: input["fields"] as! [String: Any])
        return observe([MessageTextEntity(decoder: decoder)])[0]
    case "group-call":
        let data = try! JSONSerialization.data(withJSONObject: input["payload"]!)
        guard let message = deserializeGroupCallMessage(data: data) else { return NSNull() }
        return ["randomId": String(message.randomId), "text": message.text, "entities": observe(message.entities)] as [String: Any]
    case let operation:
        let rows = input["entities"] as? [[String: Any]]
        let data = try! JSONSerialization.data(withJSONObject: rows ?? [])
        let entities = try! JSONDecoder().decode([WireEntity].self, from: data)
        switch operation {
        case "api": return observe(messageTextEntitiesFromApiEntities(entities.map(\.api)))
        case "compose-diff": return observedDiffRanges(entities.map(\.api)).map(bounds)
        case "secret-46": return observe(parseEntities(rows.map { _ in entities.map(\.secret46) }).entities)
        case "secret-73": return observe(parseEntities(entities.map(\.secret73)).entities)
        case "secret-101": return observe(parseEntities(entities.map(\.secret101)).entities)
        case "secret-144": return observe(parseEntities(entities.map(\.secret144)).entities)
        default: preconditionFailure("Unknown operation")
        }
    }
}
