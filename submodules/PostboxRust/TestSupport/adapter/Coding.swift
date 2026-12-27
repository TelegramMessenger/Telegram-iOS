import Foundation
@testable import Postbox

private struct CodingProbeRecord: PostboxCoding, Hashable {
    let number: Int32

    init(_ number: Int32) {
        self.number = number
    }

    init(decoder: PostboxDecoder) {
        self.number = decoder.decodeInt32ForKey("v", orElse: -1)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.number, forKey: "v")
    }
}

private struct CodingProbeValue: Codable {
    let v: Int32
}

private struct CodingProbeEnvelope: Codable {
    let a: [CodingProbeValue]
}

private let codingRegistration: Void = {
    declareEncodable(CodingProbeRecord.self, f: CodingProbeRecord.init(decoder:))
}()

private func codingJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func codingString(_ value: String) -> String {
    String(decoding: bytes(value), as: UTF8.self)
}

private func codingNumber(_ value: Any) -> Int32 {
    (value as! NSNumber).int32Value
}

private func codingInt64(_ value: Any) -> Int64 {
    Int64(value as! String)!
}

private func codingDouble(_ value: Any) -> Double {
    Double(bitPattern: UInt64(value as! String, radix: 16)!)
}

private func codingBits(_ value: Double) -> String {
    String(format: "%016llx", value.bitPattern)
}

private func codingRecords(_ argument: Any) -> [CodingProbeRecord] {
    (argument as! [Any]).map { CodingProbeRecord(codingNumber($0)) }
}

private func codingDictionary(_ argument: Any) -> [CodingProbeRecord: CodingProbeRecord] {
    Dictionary(uniqueKeysWithValues: (argument as! [[Any]]).map {
        (CodingProbeRecord(codingNumber($0[0])), CodingProbeRecord(codingNumber($0[1])))
    })
}

private func codingPairs(_ dictionary: [CodingProbeRecord: CodingProbeRecord]) -> [[Int32]] {
    dictionary.map { [$0.key.number, $0.value.number] }.sorted { $0[0] < $1[0] }
}

private func codingEncode(_ encoder: PostboxEncoder, field: [Any]) {
    let key = field[1] as! String
    switch field[0] as! String {
    case "i32": encoder.encodeInt32(codingNumber(field[2]), forKey: key)
    case "i64": encoder.encodeInt64(codingInt64(field[2]), forKey: key)
    case "bool": encoder.encodeBool(field[2] as! Bool, forKey: key)
    case "double": encoder.encodeDouble(codingDouble(field[2]), forKey: key)
    case "string": encoder.encodeString(codingString(field[2] as! String), forKey: key)
    case "nil": encoder.encodeNil(forKey: key)
    case "data": encoder.encodeData(bytes(field[2] as! String), forKey: key)
    case "memory":
        encoder.encodeBytes(MemoryBuffer(data: bytes(field[2] as! String)), forKey: key)
    case "write-bytes":
        let buffer = WriteBuffer()
        buffer.write(bytes(field[2] as! String))
        encoder.encodeBytes(buffer, forKey: key)
    case "read-bytes":
        let buffer = ReadBuffer(data: bytes(field[2] as! String))
        buffer.skip(Int(codingNumber(field[3])))
        encoder.encodeBytes(buffer, forKey: key)
    case "i32-array": encoder.encodeInt32Array((field[2] as! [Any]).map(codingNumber), forKey: key)
    case "i64-array": encoder.encodeInt64Array((field[2] as! [Any]).map(codingInt64), forKey: key)
    case "string-array": encoder.encodeStringArray((field[2] as! [String]).map(codingString), forKey: key)
    case "bytes-array":
        encoder.encodeBytesArray((field[2] as! [String]).map { MemoryBuffer(data: bytes($0)) }, forKey: key)
    case "data-array": encoder.encodeDataArray((field[2] as! [String]).map(bytes), forKey: key)
    case "root": encoder.encodeRootObject(CodingProbeRecord(codingNumber(field[2])))
    case "record": encoder.encodeObject(CodingProbeRecord(codingNumber(field[2])), forKey: key)
    case "record-custom":
        let value = CodingProbeRecord(codingNumber(field[2]))
        encoder.encodeObjectWithEncoder(value, encoder: value.encode, forKey: key)
    case "record-array": encoder.encodeObjectArray(codingRecords(field[2]), forKey: key)
    case "record-array-generic": encoder.encodeGenericObjectArray(codingRecords(field[2]), forKey: key)
    case "record-array-custom":
        encoder.encodeObjectArrayWithEncoder(codingRecords(field[2]), forKey: key) { value, inner in
            value.encode(inner)
        }
    case "record-dict": encoder.encodeObjectDictionary(codingDictionary(field[2]), forKey: key)
    case "record-dict-custom":
        encoder.encodeObjectDictionary(codingDictionary(field[2]), forKey: key) { value, inner in
            value.encode(inner)
        }
    case "codable-json": encoder.encodeCodable(CodingProbeValue(v: codingNumber(field[2])), forKey: key)
    case "codable": encoder.encode(CodingProbeValue(v: codingNumber(field[2])), forKey: key)
    case "codable-array":
        encoder.encodeArray((field[2] as! [Any]).map { CodingProbeValue(v: codingNumber($0)) }, forKey: key)
    case "codable-envelope":
        let values = (field[2] as! [Any]).map { CodingProbeValue(v: codingNumber($0)) }
        encoder.encode(CodingProbeEnvelope(a: values), forKey: key)
    default: fatalError("unknown coding field")
    }
}

private func codingDecode(_ decoder: PostboxDecoder, field: [Any]) -> Any {
    let key = field[1] as! String
    switch field[0] as! String {
    case "contains": return decoder.containsKey(key)
    case "nil": return decoder.decodeNilForKey(key)
    case "i32":
        if field.count == 3 { return decoder.decodeInt32ForKey(key, orElse: codingNumber(field[2])) }
        return codingJSON(decoder.decodeOptionalInt32ForKey(key))
    case "i64":
        if field.count == 3 { return String(decoder.decodeInt64ForKey(key, orElse: codingInt64(field[2]))) }
        return codingJSON(decoder.decodeOptionalInt64ForKey(key).map { String($0) })
    case "bool":
        if field.count == 3 { return decoder.decodeBoolForKey(key, orElse: field[2] as! Bool) }
        return codingJSON(decoder.decodeOptionalBoolForKey(key))
    case "double":
        if field.count == 3 { return codingBits(decoder.decodeDoubleForKey(key, orElse: codingDouble(field[2]))) }
        return codingJSON(decoder.decodeOptionalDoubleForKey(key).map(codingBits))
    case "string":
        if field.count == 3 { return decoder.decodeStringForKey(key, orElse: field[2] as! String) }
        return codingJSON(decoder.decodeOptionalStringForKey(key))
    case "data": return codingJSON(decoder.decodeDataForKey(key).map(hex))
    case "bytes": return codingJSON(decoder.decodeBytesForKey(key).map { hex($0.makeData()) })
    case "bytes-no-copy": return codingJSON(decoder.decodeBytesForKeyNoCopy(key).map { hex($0.dataNoCopy()) })
    case "i32-array": return decoder.decodeInt32ArrayForKey(key)
    case "i64-array": return decoder.decodeInt64ArrayForKey(key).map { String($0) }
    case "string-array": return decoder.decodeStringArrayForKey(key)
    case "string-array-optional": return codingJSON(decoder.decodeOptionalStringArrayForKey(key))
    case "bytes-array": return decoder.decodeBytesArrayForKey(key).map { hex($0.makeData()) }
    case "data-array": return codingJSON(decoder.decodeOptionalDataArrayForKey(key).map { $0.map(hex) })
    case "root": return codingJSON((decoder.decodeRootObject() as? CodingProbeRecord)?.number)
    case "root-hash":
        let hash = codingNumber(field[2])
        return codingJSON((decoder.decodeRootObjectWithHash(hash: hash) as? CodingProbeRecord)?.number)
    case "record": return codingJSON((decoder.decodeObjectForKey(key) as? CodingProbeRecord)?.number)
    case "record-custom":
        return codingJSON((decoder.decodeObjectForKey(key, decoder: CodingProbeRecord.init(decoder:)) as? CodingProbeRecord)?.number)
    case "record-any":
        return codingJSON(decoder.decodeAnyObjectForKey(key) { CodingProbeRecord(decoder: $0).number })
    case "record-throwing":
        return codingJSON(try! decoder.decodeObjectForKeyThrowing(key) { CodingProbeRecord(decoder: $0).number })
    case "record-array":
        let values: [CodingProbeRecord] = decoder.decodeObjectArrayForKey(key)
        return values.map(\.number)
    case "record-array-generic":
        let values: [PostboxCoding] = decoder.decodeObjectArrayForKey(key)
        return values.compactMap { ($0 as? CodingProbeRecord)?.number }
    case "record-array-direct":
        let values: [CodingProbeRecord] = decoder.decodeObjectArrayWithDecoderForKey(key)
        return values.map(\.number)
    case "record-array-optional":
        let values: [CodingProbeRecord]? = decoder.decodeOptionalObjectArrayWithDecoderForKey(key)
        return codingJSON(values?.map(\.number))
    case "record-array-custom":
        return try! decoder.decodeObjectArrayWithCustomDecoderForKey(key) { CodingProbeRecord(decoder: $0).number }
    case "record-dict":
        let values: [CodingProbeRecord: CodingProbeRecord] = decoder.decodeObjectDictionaryForKey(key)
        return codingPairs(values)
    case "record-dict-key":
        let values: [CodingProbeRecord: CodingProbeRecord] = decoder.decodeObjectDictionaryForKey(key, keyDecoder: CodingProbeRecord.init(decoder:))
        return codingPairs(values)
    case "record-dict-custom":
        let values = decoder.decodeObjectDictionaryForKey(key, keyDecoder: CodingProbeRecord.init(decoder:), valueDecoder: CodingProbeRecord.init(decoder:))
        return codingPairs(values)
    case "record-data":
        guard let (data, type) = decoder.decodeObjectDataForKey(key), case let .Object(hash) = type else { return NSNull() }
        return [hash as Any, hex(data)]
    case "value-data":
        return codingJSON(decoder.decodeObjectDataForKey(key).map { hex($0.0) })
    case "codable-json": return codingJSON(decoder.decodeCodable(CodingProbeValue.self, forKey: key)?.v)
    case "codable": return codingJSON(decoder.decode(CodingProbeValue.self, forKey: key)?.v)
    case "codable-array": return codingJSON(decoder.decodeArray([CodingProbeValue].self, forKey: key)?.map(\.v))
    case "codable-envelope": return codingJSON(decoder.decode(CodingProbeEnvelope.self, forKey: key)?.a.map(\.v))
    default: fatalError("unknown coding field")
    }
}

func codingProbe(_ op: [Any]) -> [Any] {
    _ = codingRegistration
    switch op[1] as! String {
    case "restoreMark":
        return op.dropFirst(2).map { pair -> [UInt16] in
            let fields = pair as! [String]
            let decoded = String(decoding: bytes(fields[0]), as: UTF8.self)
            return Array(restoringDroppedLeadingByteOrderMark(decoded, decodedFrom: bytes(fields[1])).utf16)
        }
    case "encode":
        let encoder = PostboxEncoder()
        for field in op.dropFirst(2) { codingEncode(encoder, field: field as! [Any]) }
        return [hex(encoder.makeData())]
    case "decode":
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[2] as! String)))
        return op.dropFirst(3).map { codingDecode(decoder, field: $0 as! [Any]) }
    case "raw":
        let data = bytes(op[3] as! String)
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: data))
        switch op[2] as! String {
        case "data": return [codingJSON(PostboxDecoder.parseDataRaw(data: data).map(hex))]
        case "i32-array": return [codingJSON(decoder.decodeInt32ArrayRaw())]
        case "i64-array": return [codingJSON(decoder.decodeInt64ArrayRaw()?.map { String($0) })]
        case "string-array": return [codingJSON(decoder.decodeStringArrayRaw())]
        case "bytes-array": return [codingJSON(decoder.decodeBytesArrayRaw()?.map { hex($0.makeData()) })]
        case "record-array": return [codingJSON(decoder.decodeObjectDataArrayRaw()?.map(hex))]
        case "record-dict": return [codingJSON(decoder.decodeObjectDataDictRaw()?.map { [hex($0.0), hex($0.1)] })]
        default: fatalError("unknown raw coding kind")
        }
    case "buffers":
        let input = bytes(op[2] as! String)
        let append = bytes(op[3] as! String)
        let writer = WriteBuffer(capacity: 2)
        writer.write(input)
        writer.write(append)
        let full = hex(writer.makeData())
        let reader = writer.makeReadBufferAndReset()
        let emptied = hex(writer.makeData())
        let first = hex(reader.readData(length: 2))
        reader.skip(1)
        let second = hex(reader.readMemoryBuffer(length: 2).makeData())
        let offset = reader.offset
        reader.reset()
        let reset = hex(reader.readData(length: 1))
        let shared = reader.sharedBufferNoCopy()
        let sharedData = hex(shared.readData(length: 2))
        writer.write(append)
        let saved = hex(reader.makeData())
        let borrowed = hex(writer.readBufferNoCopy().dataNoCopy())
        writer.reset()
        let copied = MemoryBuffer(copyOf: reader)
        let asSet = Set([copied, MemoryBuffer(data: input), reader])
        return [full, emptied, first, second, offset, reset, sharedData, saved, borrowed, hex(writer.makeData()), asSet.count]
    default: fatalError("unknown coding operation")
    }
}
