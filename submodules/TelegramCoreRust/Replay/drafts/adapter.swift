public typealias DraftMediaType = MediaDraftContentType
public enum EngineChatList {
    public typealias MediaDraftContentType = DraftMediaType
}
public struct CurrencyAmount: Codable, Equatable { let unavailable: Int }
public struct MessageTextEntity: Codable, Equatable { let start: Int32; let end: Int32; let _rawValue: Int32 }
public struct MessageIndex: Codable {}
public struct PeerId: Codable, Equatable {
    let value: Int64
    init(_ value: Int64) { self.value = value }
    func toInt64() -> Int64 { value }
}
public struct MessageId: Codable, Equatable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}
public struct EngineMessageReplySubject: Codable, Equatable {
    let messageId: MessageId
    let quote: String?
    let innerSubject: String?
}
enum AdaptedPostboxDecoder {
    struct RawObjectData: Decodable { let data: Data }
}
struct MemoryBuffer { let data: Data }
struct PostboxDecoder { let buffer: MemoryBuffer }
struct PostboxEncoder {
    func encodeObjectToRawData(_ page: InstantPage) -> Data { fatalError() }
}
public struct InstantPage: Equatable {
    let plainText: String
    init(plainText: String) { self.plainText = plainText }
    init(decoder: PostboxDecoder) { fatalError() }
}

private typealias Draft = SynchronizeableChatInputState
private typealias Fields = [String: Any]

private func draft(_ fields: Fields) throws -> Draft {
    var raw = fields
    for key in ["messageEffectId", "m.p"] {
        if let value = fields[key] as? String, let number = Int64(value) { raw[key] = number }
    }
    return try JSONDecoder().decode(Draft.self, from: JSONSerialization.data(withJSONObject: raw))
}

private func observeDraft(_ input: Fields) throws -> Any {
    let fields = input["fields"] as? Fields ?? [:]
    switch input["op"] as! String {
    case "mediaEqual":
        func media(_ record: Fields) -> MediaDraftState {
            MediaDraftState(contentType: .init(rawValue: record["t"] as! Int32)!, timestamp: record["s"] as! Int32)
        }
        return media(fields) == media(input["other"] as! Fields)
    case "construct":
        let entities = try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: fields["e"] ?? []))
        let suggestion = Draft.SuggestedPost(price: nil, timestamp: input["scheduled"] as? Int32)
        let value = Draft(replySubject: nil, text: fields["t"] as! String, entities: entities, timestamp: fields["s"] as! Int32, textSelection: nil, messageEffectId: nil, suggestedPost: suggestion)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return ["stored": encoded, "text": value.text, "entityCount": value.entities.count] as Fields
    case "pageProjection":
        let text = fields["t"] as! String
        let page = InstantPage(plainText: text)
        let value = Draft(replySubject: nil, content: .instantPage(page), timestamp: 4, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        return ["text": value.text, "entityCount": value.entities.count] as Fields
    case "modernReply":
        let id = MessageId(peerId: PeerId(Int64(input["peer"] as! String)!), namespace: input["namespace"] as! Int32, id: input["message"] as! Int32)
        let subject = EngineMessageReplySubject(messageId: id, quote: nil, innerSubject: nil)
        var merged = fields
        merged["rep"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(subject))
        guard let actual = try draft(merged).replySubject?.messageId else { return NSNull() }
        return [String(actual.peerId.toInt64()), actual.namespace, actual.id] as [Any]
    case "media":
        let data = try JSONSerialization.data(withJSONObject: fields)
        let media = try JSONDecoder().decode(MediaDraftState.self, from: data)
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(media))
    case "clear":
        let active = (input["timestamp"] as? Int32).map {
            Draft(replySubject: nil, text: "", entities: [], timestamp: $0, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        }
        let state = InternalChatInterfaceState(synchronizeableInputState: active, historyScrollMessageIndex: nil, mediaDraftState: nil, opaqueData: nil, clearedAt: input["clear"] as? Int32)
        return [state.clearedAt, state.localDraftTimestamp].map { $0.map { $0 as Any } ?? NSNull() }
    case "equal":
        return try draft(fields) == draft(input["other"] as! Fields)
    case "reply":
        guard let id = try draft(fields).replySubject?.messageId else { return NSNull() }
        return [String(id.peerId.toInt64()), id.namespace, id.id] as [Any]
    case "normalize":
        let value = try draft(fields)
        var result = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! Fields
        if let effect = value.messageEffectId { result["messageEffectId"] = String(effect) }
        return result
    default: fatalError()
    }
}

func run(_ input: [String: Any]) -> Any {
    do { return try observeDraft(input) } catch { return "invalid" }
}
