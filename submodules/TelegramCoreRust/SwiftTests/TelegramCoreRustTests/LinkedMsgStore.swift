#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

func msgStorePeer(_ id: PeerId) -> String {
    let prefix: String
    switch id.namespace {
    case Namespaces.Peer.CloudUser: prefix = "u"
    case Namespaces.Peer.CloudGroup: prefix = "g"
    case Namespaces.Peer.CloudChannel: prefix = "c"
    case Namespaces.Peer.SecretChat: prefix = "s"
    default: prefix = "p"
    }
    return "\(prefix)\(id.id._internalGetInt64Value())"
}

func msgStoreDump(_ value: Any) -> String? {
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .optional {
        guard let child = mirror.children.first else { return nil }
        if let flag = child.value as? Bool { return "\(flag)" }
        return msgStoreDump(child.value)
    }
    switch value {
    case let value as PeerId: return msgStorePeer(value)
    case let value as MessageId: return "\(msgStorePeer(value.peerId))_\(value.namespace)_\(value.id)"
    case let value as MediaId: return "m\(value.namespace):\(value.id)"
    case let value as String: return "'\(value)'"
    case let value as Bool: return value ? "true" : nil
    case let value as Data: return "x" + value.map { String(format: "%02x", $0) }.joined()
    case let value as MemoryBuffer: return msgStoreDump(value.makeData())
    case let value as Range<Int>: return "\(value.lowerBound)..\(value.upperBound)"
    case is Int, is Int32, is Int64, is UInt32, is Double, is Float: return "\(value)"
    default: break
    }
    switch mirror.displayStyle {
    case .collection, .set:
        var items = mirror.children.map { msgStoreDump($0.value) ?? "-" }
        if mirror.displayStyle == .set { items.sort() }
        return items.isEmpty ? nil : "[\(items.joined(separator: ","))]"
    case .dictionary:
        let items = mirror.children.map { child -> String in
            let pair = Array(Mirror(reflecting: child.value).children)
            return "\(msgStoreDump(pair[0].value) ?? "-"):\(msgStoreDump(pair[1].value) ?? "-")"
        }.sorted()
        return items.isEmpty ? nil : "{\(items.joined(separator: ","))}"
    case .enum:
        guard let child = mirror.children.first else { return "\(value)" }
        let payload = Mirror(reflecting: child.value)
        let inner = payload.displayStyle == .tuple ? msgStoreFields(payload) : ((child.value as? Bool).map { "\($0)" } ?? msgStoreDump(child.value) ?? "-")
        return "\(child.label ?? "")(\(inner))"
    case .tuple:
        return "(\(msgStoreFields(mirror)))"
    case .struct, .class:
        if mirror.children.count == 1, mirror.children.first?.label == "rawValue" {
            return msgStoreDump(mirror.children.first!.value) ?? "0"
        }
        return "\(String(describing: type(of: value)))(\(msgStoreFields(mirror)))"
    default:
        return "\(value)"
    }
}

private func msgStoreFields(_ mirror: Mirror) -> String {
    var chain: [Mirror] = []
    var current: Mirror? = mirror
    while let item = current {
        chain.insert(item, at: 0)
        current = item.superclassMirror
    }
    return chain.flatMap { $0.children.compactMap { child -> String? in
        guard let text = msgStoreDump(child.value) else { return nil }
        guard let label = child.label, !label.hasPrefix(".") else { return text }
        return "\(label)=\(text)"
    } }.joined(separator: ",")
}

private func msgStoreMessage(_ message: StoreMessage) -> [String] {
    var head = ""
    if case let .Id(id) = message.id { head = msgStoreDump(id)! }
    head += " time=\(message.timestamp) flags=\(message.flags.rawValue) tags=\(message.tags.rawValue)/\(message.globalTags.rawValue)/\(message.localTags.rawValue)"
    if let thread = message.threadId { head += " thread=\(thread)" }
    if let group = message.groupingKey { head += " group=\(group)" }
    if let author = message.authorId { head += " author=\(msgStorePeer(author))" }
    head += " text='\(message.text)'"
    var result = [head]
    if let forward = message.forwardInfo { result.append(msgStoreDump(forward)!) }
    result += message.attributes.map { msgStoreDump($0)! }
    result += message.media.map { msgStoreDump($0)! }
    return result
}

private func msgStoreAreaBytes(_ areas: [MediaArea]) -> [[UInt8]] {
    apiMediaAreasFromMediaAreas(areas, transaction: nil).map { item in
        let buffer = Buffer()
        Api.serializeObject(item, buffer: buffer, boxed: true)
        return [UInt8](buffer.makeData())
    }
}

func observeLinkedMsgStore(_ input: [String: Any]) throws -> Any {
    if input["op"] as! String == "venueQuery" {
        let area = MediaArea.venue(coordinates: MediaArea.Coordinates(x: 1.0, y: 2.0, width: 3.0, height: 4.0, rotation: 5.0, cornerRadius: nil),
            venue: MediaArea.Venue(latitude: 1.5, longitude: 2.5, venue: nil, address: nil, queryId: input["query"] as? Int64, resultId: input["result"] as? String))
        return msgStoreAreaBytes([area])
    }
    let data = Data(input["bytes"] as! [UInt8])
    let parsed = Api.parse(Buffer(data: data))
    let account = PeerId(1000)
    switch input["op"] as! String {
    case "message":
        guard let api = parsed as? Api.Message else { return "unparsed" }
        let namespace = (input["namespace"] as? Int32) ?? Namespaces.Message.Cloud
        let stored = StoreMessage(apiMessage: api, accountPeerId: account, peerIsForum: input["forum"] as! Bool, namespace: namespace)
        var result: [String: Any] = ["stored": stored.map(msgStoreMessage) ?? []]
        result["peer"] = apiMessagePeerId(api).map(msgStorePeer) ?? "-"
        result["peers"] = apiMessagePeerIds(api).map(msgStorePeer).joined(separator: " ")
        result["replies"] = apiMessageAssociatedMessageIds(api).map { value in
            "\(msgStoreDump(value.replyIds) ?? "-") \(msgStoreDump(value.generalIds) ?? "-")"
        } ?? "-"
        return result
    case "ephemeral":
        let api = parsed as! Api.EphemeralMessage
        let namespace = input["namespace"] as? Int32
        let stored = StoreMessage(apiEphemeralMessage: api, namespace: namespace)
        return ["stored": stored.map(msgStoreMessage) ?? [], "peers": apiEphemeralMessagePeerIds(api).map(msgStorePeer).joined(separator: " ")] as [String: Any]
    case "area":
        guard let api = parsed as? Api.MediaArea else { return "unparsed" }
        guard let area = mediaAreaFromApiMediaArea(api) else { return ["area": "-", "api": []] as [String: Any] }
        return ["area": msgStoreDump(area)!, "api": msgStoreAreaBytes([area])] as [String: Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
