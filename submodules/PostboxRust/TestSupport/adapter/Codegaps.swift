import Foundation
@testable import Postbox

private struct CodegapsScalars: Decodable {
    let wide: Int64
    let enabled: Bool
    let title: String
    let ratio: Double
}

private struct CodegapsData: Decodable {
    let v: Data
}

private struct CodegapsRaw: Decodable {
    let v: AdaptedPostboxDecoder.RawObjectData
}

private struct CodegapsNumber: Decodable {
    let number: Int32
}

private struct CodegapsNested: Decodable {
    let v: CodegapsNumber
}

private struct CodegapsOrdinalItem: Encodable {
    let i: Int32
    let v: Int32
}

private struct CodegapsOrderedItems: Encodable {
    let values: [Int32]

    func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        for value in self.values {
            try list.encode(CodegapsOrdinalItem(i: Int32(list.count), v: value))
        }
    }
}

private struct CodegapsOrdinalList: Encodable {
    let items: CodegapsOrderedItems
}

func codegapsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "keyed":
        let data = bytes(op[3] as! String)
        let decoder = AdaptedPostboxDecoder()
        do {
            switch op[2] as! String {
            case "scalars":
                let value = try decoder.decode(CodegapsScalars.self, from: data)
                return ["ok", String(value.wide), value.enabled, value.title, value.ratio]
            case "data":
                return ["ok", hex(try decoder.decode(CodegapsData.self, from: data).v)]
            case "raw":
                let value = try decoder.decode(CodegapsRaw.self, from: data).v
                return ["ok", value.typeHash, hex(value.data)]
            case "nested":
                return ["ok", try decoder.decode(CodegapsNested.self, from: data).v.number]
            default:
                fatalError("unknown codec fixture")
            }
        } catch let DecodingError.keyNotFound(key, _) {
            return ["missing-key", key.stringValue]
        } catch let DecodingError.typeMismatch(_, context) {
            return ["wrong-type", context.codingPath.map(\.stringValue)]
        } catch {
            return ["other-error"]
        }
    case "native-object":
        let decoder = PostboxDecoder(buffer: ReadBuffer(data: bytes(op[2] as! String)))
        var closureCalls = 0
        let unknown = decoder.decodeAnyObjectForKey("missing") { _ in
            closureCalls += 1
            return "unexpected object"
        }
        let invalid = decoder.decode(CodegapsNumber.self, forKey: "first")
        let valid = decoder.decode(CodegapsNumber.self, forKey: "second")
        return [unknown as Any, closureCalls, invalid?.number as Any, valid?.number as Any, decoder.decodeOptionalInt32ForKey("tail") as Any]
    case "ordinal-list":
        let values = (op[2] as! [NSNumber]).map(\.int32Value)
        let data = try! AdaptedPostboxEncoder().encode(CodegapsOrdinalList(items: CodegapsOrderedItems(values: values)))
        return [hex(data)]
    default:
        fatalError("unknown codec operation")
    }
}
