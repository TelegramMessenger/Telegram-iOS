public protocol MessageAttribute {}
public struct StarsAmount: Hashable, Codable {
    let value: Int64
    let nanos: Int32
}
enum Api {
    enum StarsAmount {
        struct Stars { let amount: Int64; let nanos: Int32 }
        struct Ton { let amount: Int64 }
        case starsAmount(Stars)
        case starsTonAmount(Ton)
    }
    enum SuggestedPost {
        struct Fields {
            let flags: Int32
            let price: StarsAmount?
            let scheduleDate: Int32?
        }
        case suggestedPost(Fields)
    }
}

public final class PostboxEncoder {
    var fields: [String: Any] = [:]
    func encodeInt32(_ value: Int32, forKey key: String) { fields[key] = value }
    func encodeCodable<T: Encodable>(_ value: T, forKey key: String) { fields[key] = try! JSONEncoder().encode(value) }
    func encodeNil(forKey key: String) { fields[key] = NSNull() }
    func memoryBuffer() -> [String: Any] { fields }
}

public final class PostboxDecoder {
    let fields: [String: Any]
    init(buffer: [String: Any]) { fields = buffer }
    func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 { fields[key] as? Int32 ?? fallback }
    func decodeOptionalInt32ForKey(_ key: String) -> Int32? { fields[key] as? Int32 }
    func decodeCodable<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = fields[key] as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    func decodeNilForKey(_ key: String) -> Bool { fields[key] is NSNull }
}

func run(_ input: [String: Any]) -> Any { observeSuggestedPost(input) }
