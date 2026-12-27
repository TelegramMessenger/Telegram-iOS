public struct PeerId: Equatable {
    let serializedValue: Int64

    public init(_ serializedValue: Int64) {
        self.serializedValue = serializedValue
    }

    public func toInt64() -> Int64 {
        serializedValue
    }
}

public struct MessageId: Equatable {
    public let peerId: PeerId
    public let namespace: Int32
    public let id: Int32

    public init(peerId: PeerId, namespace: Int32, id: Int32) {
        self.peerId = peerId
        self.namespace = namespace
        self.id = id
    }
}

public struct MediaId {}

public protocol Media: AnyObject {}

final class OtherMedia: Media {}

enum Namespaces {
    enum Message {
        static let Cloud: Int32 = 0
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

    public func decodeOptionalStringForKey(_ key: String) -> String? {
        (fields[key] as? [String: String])?["string"]
    }

    public func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 {
        decodeOptionalInt32ForKey(key) ?? fallback
    }

    public func decodeInt64ForKey(_ key: String, orElse fallback: Int64) -> Int64 {
        decodeOptionalInt64ForKey(key) ?? fallback
    }

    public func decodeInt64ArrayForKey(_ key: String) -> [Int64] {
        (fields[key] as? [String] ?? []).map { Int64($0)! }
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

    public func encodeInt64Array(_ value: [Int64], forKey key: String) {
        fields.append([key: value.map { String($0) }])
    }

    public func encodeString(_ value: String, forKey key: String) {
        fields.append([key: ["string": value]])
    }

    public func encodeNil(forKey key: String) {
        fields.append([key: NSNull()])
    }
}

func readGiveaway(_ fields: Any?) -> TelegramMediaGiveawayResults {
    TelegramMediaGiveawayResults(decoder: PostboxDecoder(fields: fields as! [String: Any]))
}

func describeGiveaway(_ value: TelegramMediaGiveawayResults) -> [String: Any] {
    let prize: [String: Any]
    switch value.prize {
    case let .premium(months):
        prize = ["kind": "premium", "months": months]
    case let .stars(amount):
        prize = ["kind": "stars", "amount": String(amount)]
    }
    return [
        "flags": value.flags.rawValue,
        "refunded": value.flags.contains(.refunded),
        "onlyNewSubscribers": value.flags.contains(.onlyNewSubscribers),
        "launch": [
            "peerId": String(value.launchMessageId.peerId.toInt64()),
            "namespace": value.launchMessageId.namespace,
            "id": value.launchMessageId.id
        ] as [String: Any],
        "additionalChannelsCount": value.additionalChannelsCount,
        "winnersPeerIds": value.winnersPeerIds.map { String($0.toInt64()) },
        "winnersCount": value.winnersCount,
        "unclaimedCount": value.unclaimedCount,
        "prize": prize,
        "untilDate": value.untilDate,
        "description": value.prizeDescription.map { $0 as Any } ?? NSNull()
    ]
}

func run(_ x: [String: Any]) -> Any {
    switch x["op"] as? String ?? "postbox" {
    case "postbox":
        let value = readGiveaway(x["fields"])
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return ["decoded": describeGiveaway(value), "encoded": encoder.fields] as [String: Any]
    case "metadata":
        let value = readGiveaway(x["fields"])
        return [
            "peerIds": value.peerIds.map { String($0.toInt64()) },
            "hasMediaId": value.id != nil,
            "isLikelyToBeUpdated": value.isLikelyToBeUpdated()
        ] as [String: Any]
    case "compare":
        let left = readGiveaway(x["left"])
        let right = readGiveaway(x["right"])
        return ["equal": left == right, "mediaEqual": left.isEqual(to: right), "semanticEqual": left.isSemanticallyEqual(to: right)]
    case "otherMedia":
        let value = readGiveaway(x["fields"])
        let other = OtherMedia()
        return ["mediaEqual": value.isEqual(to: other), "semanticEqual": value.isSemanticallyEqual(to: other)]
    case "namespaceRoundTrip":
        let value = readGiveaway(x["fields"])
        let launch = MessageId(peerId: value.launchMessageId.peerId, namespace: x["namespace"] as! Int32, id: value.launchMessageId.id)
        let constructed = TelegramMediaGiveawayResults(
            flags: value.flags,
            launchMessageId: launch,
            additionalChannelsCount: value.additionalChannelsCount,
            winnersPeerIds: value.winnersPeerIds,
            winnersCount: value.winnersCount,
            unclaimedCount: value.unclaimedCount,
            prize: value.prize,
            untilDate: value.untilDate,
            prizeDescription: value.prizeDescription
        )
        let encoder = PostboxEncoder()
        constructed.encode(encoder)
        let fields = Dictionary(uniqueKeysWithValues: encoder.fields.flatMap { $0 })
        let decoded = readGiveaway(fields)
        return [
            "originalNamespace": constructed.launchMessageId.namespace,
            "decodedNamespace": decoded.launchMessageId.namespace,
            "equal": constructed == decoded,
            "encoded": encoder.fields
        ] as [String: Any]
    default:
        preconditionFailure("Unknown giveaway fixture operation")
    }
}
