public struct Offset {
    let o: UInt32
}

public struct FlatBufferBuilder {
    let startOffset: UInt32
    let endOffset: UInt32
    var calls: [[String: Any]] = []
}

public struct TelegramCore_StarsAmount {
    public let value: Int64
    public let nanos: Int32

    static func startStarsAmount(_ builder: inout FlatBufferBuilder) -> UInt32 {
        builder.calls.append(["kind": "start", "offset": builder.startOffset])
        return builder.startOffset
    }

    static func add(value: Int64, _ builder: inout FlatBufferBuilder) {
        builder.calls.append(["kind": "addInt64", "field": "value", "value": String(value)])
    }

    static func add(nanos: Int32, _ builder: inout FlatBufferBuilder) {
        builder.calls.append(["kind": "addInt32", "field": "nanos", "value": nanos])
    }

    static func endStarsAmount(_ builder: inout FlatBufferBuilder, start: UInt32) -> Offset {
        builder.calls.append(["kind": "end", "start": start])
        return Offset(o: builder.endOffset)
    }
}

enum Api {
    enum StarsAmount {
        struct Stars {
            let amount: Int64
            let nanos: Int32
        }

        struct Ton {
            let amount: Int64
        }

        case starsAmount(Stars)
        case starsTonAmount(Ton)
    }
}

func decodeStarsFields(_ fields: [String: Any]) -> (value: Int64, nanos: Int32) {
    (Int64(fields["value"] as! String)!, fields["nanos"] as! Int32)
}

func encodeStarsAmount(_ amount: StarsAmount) -> [String: Any] {
    ["value": String(amount.value), "nanos": amount.nanos]
}

func run(_ x: [String: Any]) -> Any {
    func operand(_ key: String) -> StarsAmount {
        let fields = decodeStarsFields(x[key] as! [String: Any])
        return StarsAmount(value: fields.value, nanos: fields.nanos)
    }

    switch x["op"] as! String {
    case "add":
        return encodeStarsAmount(operand("lhs") + operand("rhs"))
    case "subtract":
        return encodeStarsAmount(operand("lhs") - operand("rhs"))
    case "zero":
        return encodeStarsAmount(.zero)
    case "format":
        let amount = operand("amount")
        return [
            "stringValue": amount.stringValue,
            "description": amount.description,
            "totalValueBits": String(amount.totalValue.bitPattern)
        ]
    case "compare":
        let lhs = operand("lhs")
        let rhs = operand("rhs")
        return ["less": lhs < rhs, "reverseLess": rhs < lhs, "equal": lhs == rhs, "distinctCount": Set([lhs, rhs]).count] as [String: Any]
    case "flatBuffers":
        let fields = decodeStarsFields(x["fields"] as! [String: Any])
        let amount = try! StarsAmount(flatBuffersObject: TelegramCore_StarsAmount(value: fields.value, nanos: fields.nanos))
        var builder = FlatBufferBuilder(startOffset: x["startOffset"] as! UInt32, endOffset: x["endOffset"] as! UInt32)
        let offset = amount.encodeToFlatBuffers(builder: &builder)
        return ["decoded": encodeStarsAmount(amount), "calls": builder.calls, "offset": offset.o] as [String: Any]
    case "apiStars":
        let fields = decodeStarsFields(x["fields"] as! [String: Any])
        return encodeStarsAmount(StarsAmount(apiAmount: .starsAmount(.init(amount: fields.value, nanos: fields.nanos))))
    case "apiTon":
        let value = Int64(x["value"] as! String)!
        return encodeStarsAmount(StarsAmount(apiAmount: .starsTonAmount(.init(amount: value))))
    case "codable":
        let data = try! JSONEncoder().encode(operand("amount"))
        var fields = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        fields["value"] = (fields["value"] as? NSNumber)?.stringValue
        let decoded = try! JSONDecoder().decode(StarsAmount.self, from: data)
        return ["encoded": fields, "decoded": encodeStarsAmount(decoded)]
    default:
        fatalError("Unknown StarsAmount replay operation")
    }
}
