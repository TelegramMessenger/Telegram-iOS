#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
import TelegramApi
@testable import TelegramCore

struct LinkedCodec {
    var decode: (Data) throws -> Any
    var encode: (Any) throws -> Data
    var flat: ((Any) -> Data?)? = nil
    var unflat: ((Data) throws -> Any?)? = nil
    var probe: ((Any, [String: Any]) throws -> Any)? = nil

    func probing<T>(_ body: @escaping (T) -> Any) -> LinkedCodec {
        var copy = self
        copy.probe = { value, _ in body(value as! T) }
        return copy
    }
}

func linkedHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func linkedData(_ hex: String) -> Data {
    let digits = Array(hex.utf8)
    return Data(stride(from: 0, to: digits.count, by: 2).map { index in
        UInt8(String(decoding: digits[index ..< index + 2], as: UTF8.self), radix: 16)!
    })
}

func linkedDecoder(_ data: Data) -> PostboxDecoder {
    PostboxDecoder(buffer: MemoryBuffer(data: data))
}

func linkedRecord(_ body: (PostboxEncoder) -> Void) -> Data {
    let encoder = PostboxEncoder()
    body(encoder)
    return encoder.makeData()
}

func linkedPostbox<T: PostboxCoding>(_ type: T.Type, _ make: ((PostboxDecoder) -> T)? = nil) -> LinkedCodec {
    let decode: (PostboxDecoder) -> T = make ?? { T(decoder: $0) }
    return LinkedCodec(
        decode: { decode(linkedDecoder($0)) },
        encode: { value in linkedRecord { (value as! T).encode($0) } }
    )
}

func linkedCodable<T: Codable>(_ type: T.Type) -> LinkedCodec {
    LinkedCodec(
        decode: { try AdaptedPostboxDecoder().decode(T.self, from: $0) },
        encode: { try AdaptedPostboxEncoder().encode($0 as! T) }
    )
}

func linkedFlat<T, F: FlatBufferObject & Verifiable>(
    _ codec: LinkedCodec,
    _ table: F.Type,
    _ write: @escaping (T, inout FlatBufferBuilder) -> Offset?,
    _ read: @escaping (F) throws -> T?
) -> LinkedCodec {
    var copy = codec
    copy.flat = { value in
        var builder = FlatBufferBuilder(initialSize: 1024)
        guard let offset = write(value as! T, &builder) else {
            return nil
        }
        builder.finish(offset: offset)
        return builder.data
    }
    copy.unflat = { data in
        var buffer = ByteBuffer(data: data)
        let root: F = FlatBuffers_getRoot(byteBuffer: &buffer)
        return try read(root)
    }
    return copy
}

private func linkedSortKey(_ value: Any) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys])) ?? Data(), as: UTF8.self)
}

func linkedDump(_ value: Any) -> Any {
    switch value {
    case let value as PeerId:
        return [value.namespace._internalGetInt32Value(), value.id._internalGetInt64Value()] as [Any]
    case let value as MessageId:
        return [linkedDump(value.peerId), value.namespace, value.id] as [Any]
    case let value as MediaId:
        return [value.namespace, value.id] as [Any]
    case let value as Data:
        return linkedHex(value)
    case let value as MemoryBuffer:
        return linkedHex(value.makeData())
    case let value as TelegramApi.Buffer:
        return linkedHex(value.makeData())
    case let value as String:
        return value
    default:
        break
    }
    let kind = type(of: value)
    if kind == Bool.self || kind == Int.self || kind == Int32.self || kind == Int64.self || kind == UInt32.self || kind == UInt8.self || kind == Int8.self || kind == UInt64.self {
        return value
    }
    if let value = value as? Double, kind == Double.self {
        return value
    }
    if let value = value as? Float, kind == Float.self {
        return Double(value)
    }
    let mirror = Mirror(reflecting: value)
    switch mirror.displayStyle {
    case .optional:
        return mirror.children.first.map { linkedDump($0.value) } ?? NSNull()
    case .collection:
        return mirror.children.map { linkedDump($0.value) }
    case .set:
        return mirror.children.map { linkedDump($0.value) }.sorted { linkedSortKey($0) < linkedSortKey($1) }
    case .dictionary:
        return mirror.children.map { child -> [Any] in
            let pair = Array(Mirror(reflecting: child.value).children)
            return [linkedDump(pair[0].value), linkedDump(pair[1].value)]
        }.sorted { linkedSortKey($0[0]) < linkedSortKey($1[0]) }
    case .enum:
        if let child = mirror.children.first {
            return [child.label ?? "": linkedDump(child.value)]
        }
        return "\(value)"
    case .tuple:
        if mirror.children.allSatisfy({ $0.label?.hasPrefix(".") ?? true }) {
            return mirror.children.map { linkedDump($0.value) }
        }
        fallthrough
    case .struct, .class:
        var result: [String: Any] = [:]
        var current: Mirror? = mirror
        while let level = current {
            for child in level.children {
                result[child.label ?? ""] = linkedDump(child.value)
            }
            current = level.superclassMirror
        }
        return result
    default:
        return "\(value)"
    }
}

private func linkedEquatable<T: Equatable>(_ lhs: T, _ rhs: Any) -> Bool {
    (rhs as? T).map { lhs == $0 } ?? false
}

func linkedSame(_ lhs: Any, _ rhs: Any) -> Any {
    if let lhs = lhs as? Media, let rhs = rhs as? Media {
        return [lhs.isEqual(to: rhs), lhs.isSemanticallyEqual(to: rhs)]
    }
    if let lhs = lhs as? Peer, let rhs = rhs as? Peer {
        return lhs.isEqual(rhs)
    }
    if let lhs = lhs as? CachedPeerData, let rhs = rhs as? CachedPeerData {
        return lhs.isEqual(to: rhs)
    }
    if let lhs = lhs as? PeerNotificationSettings, let rhs = rhs as? PeerNotificationSettings {
        return lhs.isEqual(to: rhs)
    }
    if let lhs = lhs as? PeerPresence, let rhs = rhs as? PeerPresence {
        return lhs.isEqual(to: rhs)
    }
    if let lhs = lhs as? MediaResource, let rhs = rhs as? MediaResource {
        return lhs.isEqual(to: rhs)
    }
    if let lhs = lhs as? any Equatable {
        return linkedEquatable(lhs, rhs)
    }
    return NSNull()
}

func linkedCodecRun(_ input: [String: Any], _ types: [String: LinkedCodec]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    guard let codec = types[input["type"] as? String ?? ""] else {
        throw CocoaError(.featureUnsupported)
    }
    let want = Set(input["want"] as? [String] ?? [])
    let records = (input["records"] as? [String] ?? []).map(linkedData)
    var result: [String: Any] = [:]
    let values = try records.map { data -> Any? in
        do {
            return try codec.decode(data)
        } catch {
            return nil
        }
    }
    if want.contains("fields") {
        result["fields"] = values.map { $0.map(linkedDump) ?? NSNull() }
    }
    if want.contains("bytes") {
        result["bytes"] = try values.map { value -> Any in try value.map { linkedHex(try codec.encode($0)) } ?? NSNull() }
    }
    if want.contains("same") {
        let first = try codec.decode(records[0])
        result["same"] = values.map { $0.map { linkedSame(first, $0) } ?? NSNull() }
    }
    if want.contains("matrix") {
        result["matrix"] = values.map { lhs in
            String(values.map { rhs -> Character in
                guard let lhs, let rhs else {
                    return "-"
                }
                let compared = linkedSame(lhs, rhs)
                guard let same = compared as? Bool ?? (compared as? [Bool])?.first else {
                    return "-"
                }
                return same ? "1" : "0"
            })
        }
    }
    if want.contains("probe") {
        result["probe"] = try values.map { value -> Any in try value.flatMap { value in try codec.probe.map { try $0(value, input) } } ?? NSNull() }
    }
    if want.contains("flat") {
        var flats: [Any] = []
        var back: [Any] = []
        var fields: [Any] = []
        for value in values {
            if let value, let data = codec.flat!(value) {
                flats.append(linkedHex(data))
                if let decoded = try codec.unflat!(data) {
                    back.append(linkedHex(try codec.encode(decoded)))
                    fields.append(linkedDump(decoded))
                } else {
                    back.append(NSNull())
                    fields.append(NSNull())
                }
            } else {
                flats.append(NSNull())
                back.append(NSNull())
                fields.append(NSNull())
            }
        }
        result["flat"] = flats
        result["back"] = back
        result["backFields"] = fields
    }
    if let tables = input["tables"] as? [String] {
        let checked = flatBuffers_checkedGet
        flatBuffers_checkedGet = false
        defer { flatBuffers_checkedGet = checked }
        result["tables"] = try tables.map { hex -> Any in
            do {
                guard let value = try codec.unflat!(linkedData(hex)) else {
                    return NSNull()
                }
                return ["bytes": linkedHex(try codec.encode(value)), "fields": linkedDump(value)]
            } catch {
                return "error"
            }
        }
    }
    return result
}
#endif
