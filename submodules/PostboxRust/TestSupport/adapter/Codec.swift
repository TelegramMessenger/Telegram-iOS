import Foundation
@testable import Postbox

private struct CodecRecord: Codable, PostboxCoding, Hashable {
    let n: Int32

    init(_ number: Int32) {
        self.n = number
    }

    init(decoder: PostboxDecoder) {
        self.n = decoder.decodeInt32ForKey("n", orElse: -1)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.n, forKey: "n")
    }
}

private struct CodecCollections: Codable {
    let i: [Int32]
    let l: [Int64]
    let s: [String]
    let b: [Data]
    let d: [CodecRecord: CodecRecord]

    init(_ parts: [Any]) {
        self.i = (parts[0] as! [NSNumber]).map(\.int32Value)
        self.l = (parts[1] as! [String]).map { Int64($0)! }
        self.s = (parts[2] as! [String]).map { String(decoding: bytes($0), as: UTF8.self) }
        self.b = (parts[3] as! [String]).map(bytes)
        self.d = Dictionary(uniqueKeysWithValues: (parts[4] as! [[NSNumber]]).map {
            (CodecRecord($0[0].int32Value), CodecRecord($0[1].int32Value))
        })
    }

    var observation: [Any] {
        [self.i, self.l.map { String($0) }, self.s, self.b.map(hex),
         self.d.map { [$0.key.n, $0.value.n] }.sorted { $0[0] < $1[0] }]
    }
}

private struct CodecRawEncode: Encodable {
    let child: AdaptedPostboxEncoder.RawObjectData
    let list: [AdaptedPostboxEncoder.RawObjectData]
}

private struct CodecRawDecode: Decodable {
    let child: AdaptedPostboxDecoder.RawObjectData
    let list: [AdaptedPostboxDecoder.RawObjectData]
}

private struct CodecEmpty: Codable {
    init() {}
    init(from decoder: Decoder) throws {}
    func encode(to encoder: Encoder) throws {}
}

private struct CodecNullable: Codable {
    enum CodingKeys: String, CodingKey { case n }

    let n: Int32?

    init(_ n: Int32?) {
        self.n = n
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.n = try container.decodeIfPresent(Int32.self, forKey: .n)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let n {
            try container.encode(n, forKey: .n)
        } else {
            try container.encodeNil(forKey: .n)
        }
    }
}

private protocol CodecListElement {
    static func read(_ container: inout UnkeyedDecodingContainer) throws -> Self
}

extension Int32: CodecListElement {
    fileprivate static func read(_ container: inout UnkeyedDecodingContainer) throws -> Int32 {
        try container.decode(Int32.self)
    }
}

extension Int64: CodecListElement {
    fileprivate static func read(_ container: inout UnkeyedDecodingContainer) throws -> Int64 {
        try container.decode(Int64.self)
    }
}

extension String: CodecListElement {
    fileprivate static func read(_ container: inout UnkeyedDecodingContainer) throws -> String {
        try container.decode(String.self)
    }
}

private struct CodecTypedList<Element: CodecListElement>: Decodable {
    let count: Int?
    let values: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        self.count = container.count
        var values: [Element] = []
        while !container.isAtEnd {
            values.append(try Element.read(&container))
        }
        self.values = values
    }
}

private let codecAlias: Int32 = 0x12345678
private let codecRegistration: Void = {
    declareEncodable(CodecRecord.self, f: CodecRecord.init(decoder:))
    declareEncodable(typeHash: codecAlias, CodecRecord.init(decoder:))
}()

private func codecJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func codecRaw(_ raw: AdaptedPostboxDecoder.RawObjectData) -> [Any] {
    [raw.typeHash, hex(raw.data)]
}

private func codecArray(_ kind: String, _ data: Data) throws -> Any {
    let decoder = AdaptedPostboxDecoder()
    switch kind {
    case "i32": return try decoder.decode([Int32].self, from: data, contentType: .int32Array)
    case "i64": return try decoder.decode([Int64].self, from: data, contentType: .int64Array).map { String($0) }
    case "string": return try decoder.decode([String].self, from: data, contentType: .stringArray)
    case "bytes": return try decoder.decode([Data].self, from: data, contentType: .dataArray).map(hex)
    case "objects": return try decoder.decode([CodecRecord].self, from: data, contentType: .objectArray).map(\.n)
    case "dictionary":
        let dict = try decoder.decode([CodecRecord: CodecRecord].self, from: data, contentType: .objectDict)
        return dict.map { [$0.key.n, $0.value.n] }.sorted { $0[0] < $1[0] }
    case "typed-i32":
        let list = try decoder.decode(CodecTypedList<Int32>.self, from: data, contentType: .int32Array)
        return [codecJSON(list.count), list.values]
    case "typed-i64":
        let list = try decoder.decode(CodecTypedList<Int64>.self, from: data, contentType: .int64Array)
        return [codecJSON(list.count), list.values.map { String($0) }]
    case "typed-string":
        let list = try decoder.decode(CodecTypedList<String>.self, from: data, contentType: .stringArray)
        return [codecJSON(list.count), list.values]
    case "i32-as-i64":
        return try decoder.decode(CodecTypedList<Int64>.self, from: data, contentType: .int32Array).values
    case "i64-as-i32":
        return try decoder.decode(CodecTypedList<Int32>.self, from: data, contentType: .int64Array).values
    case "i32-as-string":
        return try decoder.decode(CodecTypedList<String>.self, from: data, contentType: .int32Array).values
    default: fatalError("unknown adapted array")
    }
}

func codecProbe(_ op: [Any]) -> [Any] {
    _ = codecRegistration
    switch op[1] as! String {
    case "encode-collections":
        let encoder = PostboxEncoder()
        encoder.encode(CodecCollections(op[2] as! [Any]), forKey: "x")
        encoder.encodeBool(true, forKey: "tail")
        return [hex(encoder.makeData())]
    case "decode-collections":
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[2] as! String)))
        let tail = decoder.decodeOptionalBoolForKey("tail")
        return [codecJSON(decoder.decode(CodecCollections.self, forKey: "x")?.observation), codecJSON(tail)]
    case "encode-raw":
        let encoder = PostboxEncoder()
        let raw = (op[2] as! [NSNumber]).map { encoder.encodeObjectToRawData(CodecRecord($0.int32Value)) }
        let data = try! AdaptedPostboxEncoder().encode(CodecRawEncode(child: raw[0], list: Array(raw.dropFirst())))
        encoder.encode(CodecEmpty(), forKey: "e")
        encoder.encode(CodecNullable(nil), forKey: "x")
        return [hex(data), hex(encoder.makeData()), hex(try! AdaptedPostboxEncoder().encode(CodecEmpty()))]
    case "decode-raw":
        let data = bytes(op[2] as! String)
        let adapter = AdaptedPostboxDecoder()
        let rawDocument = try! adapter.decode(AdaptedPostboxDecoder.RawObjectData.self, from: data)
        let raw = try! adapter.decode(CodecRawDecode.self, from: data)
        let nested = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[3] as! String)))
        let empty = nested.decode(CodecEmpty.self, forKey: "e") != nil
        let nullable = nested.decode(CodecNullable.self, forKey: "x")
        return [codecRaw(rawDocument), codecRaw(raw.child), raw.list.map(codecRaw),
                empty, nullable != nil, codecJSON(nullable?.n)]
    case "native":
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[2] as! String)))
        let root = (decoder.decodeRootObject() as? CodecRecord)?.n
        let records: [CodecRecord]? = decoder.decodeOptionalObjectArrayWithDecoderForKey("a")
        let dictionary: [CodecRecord: CodecRecord] = decoder.decodeObjectDictionaryForKey("d", keyDecoder: CodecRecord.init(decoder:))
        let missing: [CodecRecord] = decoder.decodeObjectArrayForKey("missing")
        let missingGeneric: [PostboxCoding] = decoder.decodeObjectArrayForKey("missing")
        return [postboxEncodableTypeHash(CodecRecord.self), persistentHash32("CodecRecord"), codecJSON(root),
                codecJSON(records?.map(\.n)), dictionary.count, missing.count, missingGeneric.count]
    case "memory":
        let items = (op[2] as! [String]).map { MemoryBuffer(data: bytes($0)) }
        var views: [String] = []
        for item in items {
            item.withDataNoCopy { views.append(hex($0)) }
        }
        return [items.sorted().map(\.description), Set(items).count, views]
    case "array":
        do {
            return ["ok", try codecArray(op[2] as! String, bytes(op[3] as! String))]
        } catch DecodingError.dataCorrupted {
            return ["corrupted"]
        } catch DecodingError.typeMismatch {
            return ["wrong-type"]
        } catch DecodingError.keyNotFound {
            return ["missing-key"]
        } catch {
            return ["error"]
        }
    default: fatalError("unknown codec operation")
    }
}
