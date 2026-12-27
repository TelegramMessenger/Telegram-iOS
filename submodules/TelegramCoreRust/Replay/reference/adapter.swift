public protocol PostboxCoding {
    init(decoder: PostboxDecoder)
    func encode(_ encoder: PostboxEncoder)
}

public struct PostboxDecoder {
    let fields: [String: Any]

    public func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 {
        fields[key] as? Int32 ?? fallback
    }

    public func decodeOptionalInt64ForKey(_ key: String) -> Int64? {
        (fields[key] as? String).flatMap { Int64($0) }
    }

    public func decodeInt64ForKey(_ key: String, orElse fallback: Int64) -> Int64 {
        decodeOptionalInt64ForKey(key) ?? fallback
    }
}

public final class PostboxEncoder {
    var fields: [[String: Any]] = []

    public func encodeInt32(_ value: Int32, forKey key: String) {
        fields.append([key: value])
    }

    public func encodeInt64(_ value: Int64, forKey key: String) {
        fields.append([key: String(value)])
    }
}

public protocol Peer {}

struct ReplayPeerIdentifier {
    struct Id {
        let value: Int64

        func _internalGetInt64Value() -> Int64 { value }
    }

    let id: Id
}

struct ReplayAccessHash {
    let value: Int64
}

struct TelegramUser: Peer {
    let id: ReplayPeerIdentifier
    let accessHash: ReplayAccessHash?
}

struct TelegramGroup: Peer {
    let id: ReplayPeerIdentifier
}

struct TelegramChannel: Peer {
    let id: ReplayPeerIdentifier
    let accessHash: ReplayAccessHash?
}

struct TelegramCommunity: Peer {
    let id: ReplayPeerIdentifier
    let accessHash: ReplayAccessHash?
}

struct UnsupportedPeer: Peer {}

public struct FlatBufferBuilder {
    var calls: [[String: Any]] = []
}

public struct Offset {
    let value: UInt32
}

struct FlatBuffersError: Error {
    static func missingRequiredField() -> Self { Self() }
}

public struct TelegramCore_PeerReference {
    enum ValueType: String {
        case peerreferenceUser, peerreferenceGroup, peerreferenceChannel, none_
    }

    let valueType: ValueType
    let payload: Any?

    func value<T>(type: T.Type) -> T? {
        payload.flatMap { $0 as? T }
    }

    static func startPeerReference(_ builder: inout FlatBufferBuilder) -> UInt32 {
        let start = UInt32(builder.calls.count + 1)
        builder.calls.append(["call": "startPeerReference", "start": start])
        return start
    }

    static func createPeerReference(_ builder: inout FlatBufferBuilder, valueType: ValueType, valueOffset: Offset) -> Offset {
        let offset = Offset(value: UInt32(builder.calls.count + 1))
        builder.calls.append([
            "call": "createPeerReference", "valueType": valueType.rawValue,
            "valueOffset": valueOffset.value, "offset": offset.value
        ])
        return offset
    }
}

protocol FlatBufferPeerTable {
    static var table: String { get }
}

extension FlatBufferPeerTable {
    static func add(id: Int64, _ builder: inout FlatBufferBuilder) {
        builder.calls.append(["call": "add", "table": table, "id": String(id)])
    }

    static func add(accessHash: Int64, _ builder: inout FlatBufferBuilder) {
        builder.calls.append(["call": "add", "table": table, "accessHash": String(accessHash)])
    }

    static func finish(_ builder: inout FlatBufferBuilder, start: UInt32) -> Offset {
        let offset = Offset(value: UInt32(builder.calls.count + 1))
        builder.calls.append(["call": "end", "table": table, "start": start, "offset": offset.value])
        return offset
    }
}

struct TelegramCore_PeerReference_User: FlatBufferPeerTable {
    static let table = "user"
    let id: Int64
    let accessHash: Int64

    static func endPeerReference_User(_ builder: inout FlatBufferBuilder, start: UInt32) -> Offset {
        finish(&builder, start: start)
    }
}

struct TelegramCore_PeerReference_Group: FlatBufferPeerTable {
    static let table = "group"
    let id: Int64

    static func endPeerReference_Group(_ builder: inout FlatBufferBuilder, start: UInt32) -> Offset {
        finish(&builder, start: start)
    }
}

struct TelegramCore_PeerReference_Channel: FlatBufferPeerTable {
    static let table = "channel"
    let id: Int64
    let accessHash: Int64

    static func endPeerReference_Channel(_ builder: inout FlatBufferBuilder, start: UInt32) -> Offset {
        finish(&builder, start: start)
    }
}

func describeReference(_ reference: PeerReference) -> [String: String] {
    switch reference {
    case let .user(id, accessHash):
        return ["kind": "user", "id": String(id), "accessHash": String(accessHash)]
    case let .group(id):
        return ["kind": "group", "id": String(id)]
    case let .channel(id, accessHash):
        return ["kind": "channel", "id": String(id), "accessHash": String(accessHash)]
    }
}

func readPostboxReference(_ fields: Any?) -> PeerReference {
    PeerReference(decoder: PostboxDecoder(fields: fields as! [String: Any]))
}

func readPeer(_ x: [String: Any]) -> any Peer {
    let id = ReplayPeerIdentifier(id: .init(value: Int64(x["id"] as! String)!))
    let accessHash = (x["accessHash"] as? String).map { ReplayAccessHash(value: Int64($0)!) }
    switch x["kind"] as! String {
    case "user": return TelegramUser(id: id, accessHash: accessHash)
    case "group": return TelegramGroup(id: id)
    case "channel": return TelegramChannel(id: id, accessHash: accessHash)
    case "community": return TelegramCommunity(id: id, accessHash: accessHash)
    case "unsupported": return UnsupportedPeer()
    default: preconditionFailure("Unknown fixture peer")
    }
}

func readFlatBufferTable(_ x: [String: Any]) -> Any {
    let id = Int64(x["id"] as! String)!
    switch x["table"] as! String {
    case "user":
        return TelegramCore_PeerReference_User(id: id, accessHash: Int64(x["accessHash"] as! String)!)
    case "group":
        return TelegramCore_PeerReference_Group(id: id)
    case "channel":
        return TelegramCore_PeerReference_Channel(id: id, accessHash: Int64(x["accessHash"] as! String)!)
    default:
        preconditionFailure("Unknown fixture table")
    }
}

func run(_ x: [String: Any]) -> Any {
    switch x["op"] as? String ?? "postbox" {
    case "postbox":
        let reference = readPostboxReference(x["fields"])
        let encoder = PostboxEncoder()
        reference.encode(encoder)
        return ["decoded": describeReference(reference), "encoded": encoder.fields] as [String: Any]
    case "peer":
        guard let reference = PeerReference(readPeer(x)) else { return NSNull() }
        return describeReference(reference)
    case "equality":
        let left = readPostboxReference(x["left"])
        let right = readPostboxReference(x["right"])
        return ["equal": left == right, "setCount": Set([left, right]).count] as [String: Any]
    case "flatEncode":
        let reference = readPostboxReference(x["fields"])
        var builder = FlatBufferBuilder()
        let offset = reference.encodeToFlatBuffers(builder: &builder)
        return ["calls": builder.calls, "offset": offset.value] as [String: Any]
    case "flatDecode":
        let valueType = TelegramCore_PeerReference.ValueType(rawValue: x["valueType"] as! String)!
        let payload = (x["payload"] as? [String: Any]).map(readFlatBufferTable)
        let object = TelegramCore_PeerReference(valueType: valueType, payload: payload)
        do {
            return ["decoded": describeReference(try PeerReference(flatBuffersObject: object))]
        } catch is FlatBuffersError {
            return ["error": "missingRequiredField"]
        } catch {
            preconditionFailure("Unexpected fixture error")
        }
    default:
        preconditionFailure("Unknown reference fixture operation")
    }
}
