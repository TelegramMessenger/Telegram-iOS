public protocol PostboxCoding {
    init(decoder: PostboxDecoder)
    func encode(_ encoder: PostboxEncoder)
}

public struct PostboxDecoder {
    let values: [String: Any]

    public func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        values[key] as? T
    }

    public func decodeOptionalStringForKey(_ key: String) -> String? {
        values[key] as? String
    }
}

public final class PostboxEncoder {
    var values: [String: Any] = [:]

    public func encode<T: Encodable>(_ value: T, forKey key: String) {
        values[key] = value
    }

    public func encodeString(_ value: String, forKey key: String) {
        values[key] = value
    }
}

public struct PeerId {
    private let value: Int64

    public init(_ value: Int64) {
        self.value = value
    }

    public func toInt64() -> Int64 {
        value
    }
}

private func logTime(_ value: Any) -> Double {
    if let time = value as? Double { return time }
    switch value as! String {
    case "nan": return .nan
    case "inf": return .infinity
    case "-inf": return -.infinity
    default: preconditionFailure("Unknown time fixture")
    }
}

private func appLogStoredResult(_ input: [String: Any]) throws -> [String: Any] {
    var stored = input
    if var content = input["c"] as? [String: Any], let peer = content["p"] as? String, let id = Int64(peer) {
        content["p"] = id
        stored["c"] = content
    }
    let decoded = try JSONDecoder().decode(SynchronizeAppLogEventsOperation.self, from: JSONSerialization.data(withJSONObject: stored))
    let encoder = PostboxEncoder()
    decoded.encode(encoder)
    let operation = SynchronizeAppLogEventsOperation(decoder: PostboxDecoder(values: encoder.values))
    let encoded = try JSONEncoder().encode(operation)
    var result = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    if var content = result["c"] as? [String: Any], let peer = content["p"] as? NSNumber {
        content["p"] = String(peer.int64Value)
        result["c"] = content
    }
    return ["stored": result, "bytes": appLogEventSize(operation)!]
}

func run(_ x: [String: Any]) -> Any {
    switch x["operation"] as! String {
    case "limits":
        return ["eventBytes": AppLogEventLimits.eventBytes, "queueCount": AppLogEventLimits.queueCount, "queueBytes": AppLogEventLimits.queueBytes, "lifetime": AppLogEventLimits.lifetime, "futureTolerance": AppLogEventLimits.futureTolerance, "requestTimeout": AppLogEventLimits.requestTimeout] as [String: Any]
    case "accepts":
        return AppLogEventLimits.accepts(time: logTime(x["time"]!), now: logTime(x["now"]!), bytes: x["bytes"] as! Int)
    case "stored":
        do { return try appLogStoredResult(x["stored"] as! [String: Any]) }
        catch DecodingError.typeMismatch(_, _) { return ["error": "typeMismatch"] }
        catch { preconditionFailure(String(describing: error)) }
    case "payloadSize":
        let payload = String(repeating: "a", count: x["length"] as! Int)
        let operation = SynchronizeAppLogEventsOperation(content: .add(time: 100000, type: "app.foreground", peerId: nil, data: .string(payload)), collectionId: "session-a")
        let bytes = appLogEventSize(operation)!
        return ["bytes": bytes, "accepted": AppLogEventLimits.accepts(time: 100000, now: 100000, bytes: bytes)] as [String: Any]
    case "unencodable":
        let operation = SynchronizeAppLogEventsOperation(content: .add(time: logTime(x["time"]!), type: "app.foreground", peerId: nil, data: .null))
        return appLogEventSize(operation).map { $0 as Any } ?? NSNull()
    default:
        preconditionFailure("Unknown app log operation")
    }
}
