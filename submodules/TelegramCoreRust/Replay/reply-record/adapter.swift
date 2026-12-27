public protocol MessageAttribute {}
public struct PeerId {
    let raw: Int64
    init(_ raw: Int64) { self.raw = raw }
    func toInt64() -> Int64 { raw }
}
public struct MessageId {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}
public enum EngineMessageReplyInnerSubject {
    case todoItem(Int32)
    case pollOption(Data)
}
public struct EngineMessageReplyQuote {
    let text: String
    let offset: Int?
    let entities: [Int]
    let media: Int?
}
public final class PostboxEncoder {
    var fields: [String: Any] = [:]
    func encodeInt64(_ value: Int64, forKey key: String) { fields[key] = value }
    func encodeInt32(_ value: Int32, forKey key: String) { fields[key] = value }
    func encodeString(_ value: String, forKey key: String) { fields[key] = value }
    func encodeBool(_ value: Bool, forKey key: String) { fields[key] = value }
    func encodeData(_ value: Data, forKey key: String) { fields[key] = value }
    func encodeCodable(_ value: EngineMessageReplyQuote, forKey key: String) { fields[key] = value }
    func encodeNil(forKey key: String) { fields[key] = NSNull() }
    func memoryBuffer() -> [String: Any] { fields }
}
public final class PostboxDecoder {
    let fields: [String: Any]
    init(buffer: [String: Any]) { fields = buffer }
    func decodeInt64ForKey(_ key: String, orElse fallback: Int64) -> Int64 { fields[key] as? Int64 ?? fallback }
    func decodeOptionalInt64ForKey(_ key: String) -> Int64? { fields[key] as? Int64 }
    func decodeOptionalInt32ForKey(_ key: String) -> Int32? { fields[key] as? Int32 }
    func decodeOptionalStringForKey(_ key: String) -> String? { fields[key] as? String }
    func decodeDataForKey(_ key: String) -> Data? { fields[key] as? Data }
    func decodeCodable<T>(_ type: T.Type, forKey key: String) -> T? { fields[key] as? T }
    func decodeBoolForKey(_ key: String, orElse fallback: Bool) -> Bool { fields[key] as? Bool ?? fallback }
    func containsKey(_ key: String) -> Bool { fields[key] != nil }
    func decodeNilForKey(_ key: String) -> Bool { fields[key] is NSNull }
}
func run(_ input: [String: Any]) -> Any { observeReplyRecord(input) }
