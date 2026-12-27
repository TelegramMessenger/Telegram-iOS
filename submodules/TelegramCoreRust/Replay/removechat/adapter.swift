public protocol PostboxCoding {
    init(decoder: PostboxDecoder)
    func encode(_ encoder: PostboxEncoder)
}

public struct PeerId {
    let serializedValue: Int64

    public init(_ serializedValue: Int64) {
        self.serializedValue = serializedValue
    }

    public func toInt64() -> Int64 {
        serializedValue
    }
}

public struct MessageId {
    public let peerId: PeerId
    public let namespace: Int32
    public let id: Int32

    public init(peerId: PeerId, namespace: Int32, id: Int32) {
        self.peerId = peerId
        self.namespace = namespace
        self.id = id
    }
}

public struct PostboxDecoder {
    let fields: [String: Any]

    public func decodeOptionalInt32ForKey(_ key: String) -> Int32? {
        fields[key] as? Int32
    }

    public func decodeOptionalInt64ForKey(_ key: String) -> Int64? {
        (fields[key] as? String).flatMap { Int64($0) }
    }

    public func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 {
        decodeOptionalInt32ForKey(key) ?? fallback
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

    public func encodeNil(forKey key: String) {
        fields.append([key: NSNull()])
    }
}

func describeRemoval(_ operation: CloudChatRemoveChatOperation) -> [String: Any] {
    let topMessage = operation.topMessageId.map { message -> Any in
        [
            "peerId": String(message.peerId.toInt64()),
            "namespace": message.namespace,
            "id": message.id
        ] as [String: Any]
    } ?? NSNull()
    return [
        "peerId": String(operation.peerId.toInt64()),
        "reportChatSpam": operation.reportChatSpam,
        "deleteGloballyIfPossible": operation.deleteGloballyIfPossible,
        "topMessageId": topMessage
    ]
}

func constructRemoval(_ values: [String: Any]) -> CloudChatRemoveChatOperation {
    let topMessage = (values["topMessageId"] as? [String: Any]).map { message in
        MessageId(
            peerId: PeerId(Int64(message["peerId"] as! String)!),
            namespace: message["namespace"] as! Int32,
            id: message["id"] as! Int32
        )
    }
    return CloudChatRemoveChatOperation(
        peerId: PeerId(Int64(values["peerId"] as! String)!),
        reportChatSpam: values["reportChatSpam"] as! Bool,
        deleteGloballyIfPossible: values["deleteGloballyIfPossible"] as! Bool,
        topMessageId: topMessage
    )
}

func run(_ x: [String: Any]) -> Any {
    let values = x["values"] as? [String: Any]
    let operation = values.map(constructRemoval) ?? CloudChatRemoveChatOperation(
        decoder: PostboxDecoder(fields: x["fields"] as! [String: Any])
    )
    let encoder = PostboxEncoder()
    operation.encode(encoder)

    if values != nil {
        let fields = Dictionary(uniqueKeysWithValues: encoder.fields.flatMap { $0 })
        let roundTrip = CloudChatRemoveChatOperation(decoder: PostboxDecoder(fields: fields))
        return [
            "constructed": describeRemoval(operation),
            "decoded": describeRemoval(roundTrip),
            "encoded": encoder.fields
        ] as [String: Any]
    }
    return ["decoded": describeRemoval(operation), "encoded": encoder.fields] as [String: Any]
}
