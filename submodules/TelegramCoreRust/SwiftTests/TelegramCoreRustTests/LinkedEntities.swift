#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

func observeLinkedEntities(_ input: [String: Any]) throws -> Any {
    func decode<T: Decodable>(_ type: T.Type, _ key: String) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: input[key]!))
    }
    func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
    func reader(_ encoder: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    switch input["op"] as? String {
    case "wireRange":
        let range = MessageTextEntity.wireRange((input["offset"] as! NSNumber).int32Value, (input["length"] as! NSNumber).int32Value)
        return [range.lowerBound, range.upperBound]
    case "json":
        do {
            return try object(decode(MessageTextEntity.self, "entity"))
        } catch is DecodingError {
            return NSNull()
        }
    case "postbox":
        let entity: MessageTextEntity
        if let fields = input["fields"] as? [String: NSNumber] {
            let storage = PostboxEncoder()
            for (key, value) in fields {
                storage.encodeInt32(value.int32Value, forKey: key)
            }
            entity = MessageTextEntity(decoder: reader(storage))
        } else {
            entity = try decode(MessageTextEntity.self, "entity")
        }
        let storage = PostboxEncoder()
        entity.encode(storage)
        let fields = reader(storage)
        let keys = input["keys"] as! [String]
        return [
            "entity": try object(entity),
            "fields": keys.map { fields.decodeOptionalInt32ForKey($0) },
            "decoded": try object(MessageTextEntity(decoder: reader(storage)))
        ] as [String: Any]
    case "attribute":
        let storage = PostboxEncoder()
        TextEntitiesMessageAttribute(entities: try decode([MessageTextEntity].self, "entities")).encode(storage)
        let attribute = TextEntitiesMessageAttribute(decoder: reader(storage))
        return [
            "entities": try object(attribute.entities),
            "peers": attribute.associatedPeerIds.map { $0.toInt64() },
            "entityPeers": attribute.entities.map { $0.associatedPeerIds.map { $0.toInt64() } },
            "media": attribute.associatedMediaIds.map { [Int64($0.namespace), $0.id] }
        ] as [String: Any]
    case "clip":
        let range = NSRange(location: input["at"] as! Int, length: input["length"] as! Int)
        let entities = try decode([MessageTextEntity].self, "entities")
        return try object(messageTextEntitiesInRange(entities: entities, range: range, onlyQuoteable: input["quote"] as! Bool))
    case "trim":
        let entities = try decode([MessageTextEntity].self, "entities")
        let result = trimStringWithEntities(string: input["text"] as! String, entities: entities, maxLength: input["limit"] as! Int)
        return try object(TextWithEntities(text: result.string, entities: result.entities))
    case "quoteLimit":
        return try quoteMaxLength(appConfig: decode(AppConfiguration.self, "config"))
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
