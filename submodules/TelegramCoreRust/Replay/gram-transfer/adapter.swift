struct PeerId: Equatable {
    let value: Int64
}

struct MessageId: Equatable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

enum Namespaces {
    enum Message {
        static let Cloud: Int32 = 0
    }
}

enum StoreMessageId {
    case Id(MessageId)
    case Partial(PeerId, Int32)
}

struct StoreMessageFlags: OptionSet {
    let rawValue: UInt32
    static let Incoming = Self(rawValue: 4)
}

struct StoreMessage {
    let id: StoreMessageId
    let flags: StoreMessageFlags
    let forwardInfo: Bool?
    let media: [Any]
}

enum TelegramMediaActionType {
    case gramTransfer(amount: Int64, peerAddress: String, transactionId: String, comment: String?, commentEncrypted: Bool, onrampProviderName: String?)
    case historyScreenshot
}

struct TelegramMediaAction {
    let action: TelegramMediaActionType
}

struct OtherMedia {}

public protocol MessageAttribute {}
public protocol PendingMessageActionData {}

public struct PostboxDecoder {
    let fields: [String: Any]

    func decodeStringForKey(_ key: String, orElse fallback: String) -> String {
        decodeOptionalStringForKey(key) ?? fallback
    }

    func decodeInt32ForKey(_ key: String, orElse fallback: Int32) -> Int32 {
        decodeOptionalInt32ForKey(key) ?? fallback
    }

    func decodeOptionalStringForKey(_ key: String) -> String? { fields[key] as? String }
    func decodeOptionalInt32ForKey(_ key: String) -> Int32? { fields[key] as? Int32 }
}

public final class PostboxEncoder {
    var fields: [[String: Any]] = []

    func encodeInt32(_ value: Int32, forKey key: String) { fields.append([key: value]) }
    func encodeString(_ value: String, forKey key: String) { fields.append([key: value]) }
    func encodeNil(forKey key: String) { fields.append([key: NSNull()]) }
}

struct OtherPendingAction: PendingMessageActionData {}

func transferReplayAttribute(_ fields: [String: Any]) -> PendingWalletTransferMessageAttribute {
    PendingWalletTransferMessageAttribute(
        operationId: fields["operationId"] as? String ?? "transfer-replay",
        expiresAt: fields["expiresAt"] as? Int32 ?? 90,
        previousMessageId: fields["previousMessageId"] as? Int32 ?? 0,
        msgHash: fields["msgHash"] as? String,
        transactionId: fields["transactionId"] as? String,
        chainTraceId: fields["chainTraceId"] as? String,
        serverMessageId: fields["serverMessageId"] as? Int32
    )
}

func transferReplaySnapshot(_ value: PendingWalletTransferMessageAttribute) -> [String: Any] {
    var fields: [String: Any] = ["operationId": value.operationId, "expiresAt": value.expiresAt, "previousMessageId": value.previousMessageId]
    fields["msgHash"] = value.msgHash.map { $0 as Any }
    fields["transactionId"] = value.transactionId.map { $0 as Any }
    fields["chainTraceId"] = value.chainTraceId.map { $0 as Any }
    fields["serverMessageId"] = value.serverMessageId.map { $0 as Any }
    fields["resolvedMessageId"] = value.resolvedMessageId.map { $0 as Any }
    return fields
}

func transferReplayAttributeOperation(_ operation: String, input: [String: Any]) -> Any {
    if operation == "codec" {
        let fields = (input["fields"] as! [[String: Any]]).flatMap { $0 }
        let decoder = PostboxDecoder(fields: Dictionary(uniqueKeysWithValues: fields))
        let decoded = PendingWalletTransferMessageAttribute(decoder: decoder)
        let encoder = PostboxEncoder()
        decoded.encode(encoder)
        return ["decoded": transferReplaySnapshot(decoded), "encoded": encoder.fields] as [String: Any]
    }

    let original = transferReplayAttribute(input["value"] as? [String: Any] ?? [:])
    let updated: PendingWalletTransferMessageAttribute
    switch operation {
    case "accept":
        updated = original.accepting(msgHash: input["msgHash"] as! String, receivedAt: input["receivedAt"] as! Int32)
    case "renew":
        updated = original.renewingPreparation(expiresAt: input["expiresAt"] as! Int32)
    case "resolveTransaction":
        updated = original.resolving(transactionId: input["transactionId"] as! String)
    case "resolveTrace":
        updated = original.resolving(chainTraceId: input["chainTraceId"] as! String)
    case "resolveServer":
        updated = original.resolving(serverMessageId: input["serverMessageId"] as! Int32)
    case "equal":
        return original.isEqual(to: transferReplayAttribute(input["other"] as! [String: Any]))
    case "otherAction":
        return original.isEqual(to: OtherPendingAction())
    default:
        preconditionFailure("Unknown pending transfer replay operation")
    }
    return ["value": transferReplaySnapshot(updated), "sameInstance": original === updated] as [String: Any]
}

func run(_ x: [String: Any]) -> Any {
    if let operation = x["operation"] as? String {
        return transferReplayAttributeOperation(operation, input: x)
    }
    let peer = PeerId(value: Int64(x["peerId"] as? String ?? "42")!)
    let messagePeer = PeerId(value: Int64(x["messagePeerId"] as? String ?? String(peer.value))!)
    let namespace = x["namespace"] as? Int32 ?? 0
    let messageId = x["messageId"] as? Int32 ?? 7
    let media = (x["media"] as! [[String: String]]).map { entry -> Any in
        switch entry["kind"] {
        case "transfer":
            return TelegramMediaAction(action: .gramTransfer(amount: 5, peerAddress: "recipient", transactionId: entry["transactionId"]!, comment: nil, commentEncrypted: false, onrampProviderName: nil))
        case "otherAction":
            return TelegramMediaAction(action: .historyScreenshot)
        case "otherMedia":
            return OtherMedia()
        default:
            preconditionFailure("Unknown transfer replay media")
        }
    }
    let message = StoreMessage(
        id: x["partial"] as? Bool == true ? .Partial(messagePeer, namespace) : .Id(.init(peerId: messagePeer, namespace: namespace, id: messageId)),
        flags: x["incoming"] as? Bool == true ? [.Incoming] : [],
        forwardInfo: x["forwarded"] as? Bool == true ? true : nil,
        media: media
    )
    var input = x["pending"] as? [String: Any] ?? [:]
    if let transactionId = x["transactionId"] as? String {
        input["transactionId"] = transactionId
    }
    return walletTransferMessageMatches(message, peerId: peer, pending: transferReplayAttribute(input))
}
