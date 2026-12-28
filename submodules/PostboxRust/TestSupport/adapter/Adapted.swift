import Foundation
import Postbox

private struct ProbeChunk: Codable {
    let id: Int32
    let data: Data
}
private struct ProbeEnvelope: Codable {
    let count: Int32
    let ident: Int64
    let enabled: Bool
    let label: String
    let fraction: Double
    let ids: [Int32]
    let wide: [Int64]
    let titles: [String]
    let chunks: [ProbeChunk]
    let files: [Data]
    let extra: ProbeChunk?
}

func adaptedProbe(_ op: [Any]) -> [Any] {
    let input = try! JSONSerialization.data(withJSONObject: op[1])
    let record = try! JSONDecoder().decode(ProbeEnvelope.self, from: input)
    let encoded = try! AdaptedPostboxEncoder().encode(record)
    let value = try! AdaptedPostboxDecoder().decode(ProbeEnvelope.self, from: encoded)
    let output = try! JSONEncoder().encode(value)
    return [try! JSONSerialization.jsonObject(with: output)]
}

private struct ArrayRecord<Value: Codable>: Codable {
    let values: Value
}

private struct ArrayKey: Codable, Hashable {
    let id: Int32
}

func arrayRecordProbe(_ op: [Any]) -> [Any] {
    func read<T: Codable>(_ values: T) -> [Any] {
        let encoder = PostboxEncoder()
        encoder.encode(ArrayRecord(values: values), forKey: "v")
        var data = encoder.makeData()
        func decode(_ bytes: Data) -> Any {
            let record = PostboxDecoder(buffer: MemoryBuffer(data: bytes)).decode(ArrayRecord<T>.self, forKey: "v")
            return try! JSONSerialization.jsonObject(with: JSONEncoder().encode(record), options: .fragmentsAllowed)
        }
        let roundTrip = decode(data)
        guard op.count == 4 else { return [roundTrip] }
        let offset = data.range(of: Data("values".utf8))!.upperBound + 1 + (op[2] as! Int)
        let bits = UInt32(bitPattern: (op[3] as! NSNumber).int32Value)
        data.replaceSubrange(offset..<(offset + 4), with: (0..<4).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) })
        return [roundTrip, decode(data)]
    }
    switch op[1] as! String {
    case "small": return read([Int32(1), 2, 3])
    case "wide": return read([Int64(1), 2, 3])
    case "names": return read(["abc", "def"])
    case "single": return read(["abcdef"])
    case "bytes": return read([Data([1, 2, 3]), Data([4])])
    case "table": return read([ArrayKey(id: 1): ArrayKey(id: 10)])
    case "chunks": return read([ProbeChunk(id: 1, data: Data([1, 2, 3])), ProbeChunk(id: 2, data: Data([4, 5, 6]))])
    case "large": return read([ProbeChunk(id: 1, data: Data([1, 2, 3])), ProbeChunk(id: 2, data: Data(repeating: 0xab, count: 3 * 1024 * 1024)), ProbeChunk(id: 3, data: Data([4, 5]))])
    default: preconditionFailure()
    }
}
