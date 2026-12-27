import Foundation
@testable import Postbox

private enum ProbeKey: String, CodingKey {
    case field
}

func checkCodingGuard(_ name: String) throws {
    let encoder = _AdaptedPostboxEncoder(typeHash: 1)
    let decoder = _AdaptedPostboxDecoder(data: Data(), contentType: .object)
    let scalar = _AdaptedPostboxEncoder.SingleValueContainer(codingPath: [], userInfo: [:])
    let reader = _AdaptedPostboxDecoder.SingleValueContainer(codingPath: [], userInfo: [:])
    let keyed = _AdaptedPostboxEncoder.KeyedContainer<ProbeKey>(codingPath: [], userInfo: [:], typeHash: 1)
    let fields = _AdaptedPostboxDecoder.KeyedContainer<ProbeKey>(data: Data(), codingPath: [], userInfo: [:])
    let array = _AdaptedPostboxEncoder.UnkeyedContainer(codingPath: [], userInfo: [:])
    let items = _AdaptedPostboxDecoder.UnkeyedContainer(data: Data(), codingPath: [], userInfo: [:], content: .int32Array([]))
    switch name {
    case "duplicate_type":
        _ = FixturePeer.register
        declareEncodable(FixturePeer.self, f: { FixturePeer(decoder: $0) })
    case "duplicate_hash":
        for _ in 0..<2 { declareEncodable(typeHash: 731) { FixturePeer(decoder: $0) } }
    case "encode_nil": try scalar.encodeNil()
    case "decode_nil": _ = reader.decodeNil()
    case "encode_bool": try scalar.encode(true)
    case "decode_bool": _ = try reader.decode(Bool.self)
    case "encode_string": try scalar.encode("test")
    case "decode_string": _ = try reader.decode(String.self)
    case "encode_double": try scalar.encode(Double(1))
    case "decode_double": _ = try reader.decode(Double.self)
    case "encode_float": try scalar.encode(Float(1))
    case "decode_float": _ = try reader.decode(Float.self)
    case "encode_int": try scalar.encode(Int(1))
    case "decode_int": _ = try reader.decode(Int.self)
    case "encode_int8": try scalar.encode(Int8(1))
    case "decode_int8": _ = try reader.decode(Int8.self)
    case "encode_int16": try scalar.encode(Int16(1))
    case "decode_int16": _ = try reader.decode(Int16.self)
    case "encode_int32": try scalar.encode(Int32(1))
    case "decode_int32": _ = try reader.decode(Int32.self)
    case "encode_int64": try scalar.encode(Int64(1))
    case "decode_int64": _ = try reader.decode(Int64.self)
    case "encode_uint": try scalar.encode(UInt(1))
    case "decode_uint": _ = try reader.decode(UInt.self)
    case "encode_uint8": try scalar.encode(UInt8(1))
    case "decode_uint8": _ = try reader.decode(UInt8.self)
    case "encode_uint16": try scalar.encode(UInt16(1))
    case "decode_uint16": _ = try reader.decode(UInt16.self)
    case "encode_uint32": try scalar.encode(UInt32(1))
    case "decode_uint32": _ = try reader.decode(UInt32.self)
    case "encode_uint64": try scalar.encode(UInt64(1))
    case "decode_uint64": _ = try reader.decode(UInt64.self)
    case "encode_generic": try scalar.encode([1, 2])
    case "decode_generic": _ = try reader.decode([Int].self)
    case "scalar_data": _ = scalar.makeData(addHeader: true, isDictionary: false)
    case "raw_encode": try AdaptedPostboxEncoder.RawObjectData(typeHash: 1, data: Data()).encode(to: encoder)
    case "scalar_encoder": _ = encoder.singleValueContainer()
    case "raw_decode": _ = try AdaptedPostboxDecoder.RawObjectData(from: decoder)
    case "scalar_decoder": _ = decoder.singleValueContainer()
    case "field_array": _ = keyed.nestedUnkeyedContainer(forKey: .field)
    case "field_object": _ = keyed.nestedContainer(keyedBy: ProbeKey.self, forKey: .field)
    case "object_super_encoder": _ = keyed.superEncoder()
    case "field_super_encoder": _ = keyed.superEncoder(forKey: .field)
    case "all_fields": _ = fields.allKeys
    case "read_field_array": _ = try fields.nestedUnkeyedContainer(forKey: .field)
    case "read_field_object": _ = try fields.nestedContainer(keyedBy: ProbeKey.self, forKey: .field)
    case "object_super_decoder": _ = try fields.superDecoder()
    case "field_super_decoder": _ = try fields.superDecoder(forKey: .field)
    case "array_nil": try array.encodeNil()
    case "array_object": _ = array.nestedContainer(keyedBy: ProbeKey.self)
    case "array_array": _ = array.nestedUnkeyedContainer()
    case "array_super_encoder": _ = array.superEncoder()
    case "array_data": _ = array.makeData()
    case "read_array_nil": _ = try items.decodeNil()
    case "read_array_array": _ = try items.nestedUnkeyedContainer()
    case "read_array_object": _ = try items.nestedContainer(keyedBy: ProbeKey.self)
    case "array_super_decoder": _ = try items.superDecoder()
    case "raw_array": _ = try AdaptedPostboxDecoder().decode(AdaptedPostboxDecoder.RawObjectData.self, from: Data(), contentType: .int32Array)
    case "object_as_array": _ = decoder.unkeyedContainer()
    case "unbounded_integer": try keyed.encode(Int(1), forKey: .field)
    case "wrong_binary_type": _ = try items.decode(Data.self)
    case "binary_as_object":
        let bytes = _AdaptedPostboxDecoder.UnkeyedContainer(data: Data(), codingPath: [], userInfo: [:], content: .dataArray([Data()]))
        _ = try bytes.decode([Int].self)
    case "mixed_array":
        try array.encode(Int32(1))
        try array.encode(Int64(2))
        _ = array.makeData(addHeader: true, isDictionary: false)
    default: exit(2)
    }
}
