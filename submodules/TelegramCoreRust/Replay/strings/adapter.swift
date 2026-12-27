private struct BufferCursor {
    let data: Data
    let index: Data.Index

    func advanced(by offset: Int) -> BufferCursor {
        BufferCursor(data: data, index: index + offset)
    }
}

private extension Data {
    init(bytes: BufferCursor, count: Int) {
        self = Data(bytes.data[bytes.index ..< bytes.index + count])
    }
}

private final class ReadBuffer {
    private let bytes: Data
    private(set) var offset = 0

    var memory: BufferCursor {
        BufferCursor(data: bytes, index: bytes.startIndex)
    }

    init(data: Data) {
        bytes = data
    }

    func read(_ value: inout Int8, offset destinationOffset: Int, length: Int) {
        precondition(destinationOffset == 0 && length == 1)
        value = Int8(bitPattern: bytes[bytes.startIndex + offset])
        offset += 1
    }

    func read(_ value: inout Int32, offset destinationOffset: Int, length: Int) {
        precondition(destinationOffset == 0 && length == 4)
        var bits: UInt32 = 0
        for index in 0 ..< length {
            bits |= UInt32(bytes[bytes.startIndex + offset + index]) << (index * 8)
        }
        value = Int32(bitPattern: bits)
        offset += length
    }

    func skip(_ length: Int) {
        offset += length
    }
}

private final class WriteBuffer {
    private var bytes = Data()

    func write(_ value: inout Int8, offset: Int, length: Int) {
        precondition(offset == 0 && length == 1)
        bytes.append(UInt8(bitPattern: value))
    }

    func write(_ value: inout Int32, offset: Int, length: Int) {
        precondition(offset == 0 && length == 4)
        let bits = UInt32(bitPattern: value)
        for index in 0 ..< length {
            bytes.append(UInt8(truncatingIfNeeded: bits >> (index * 8)))
        }
    }

    func write(_ data: Data) {
        bytes.append(data)
    }

    func makeData() -> Data {
        bytes
    }
}

private func makePack(version: Int32, entries: [[String: String]]) -> Localization {
    Localization(version: version, entries: entries.map { entry in
        let key = entry["key"]!
        if let value = entry["value"] {
            return .string(key: key, value: value)
        }
        return .pluralizedString(key: key, zero: entry["zero"], one: entry["one"], two: entry["two"], few: entry["few"], many: entry["many"], other: entry["other"]!)
    })
}

private func describe(_ entry: LocalizationEntry) -> [String: String] {
    switch entry {
    case let .string(key, value):
        return ["key": key, "value": value]
    case let .pluralizedString(key, zero, one, two, few, many, other):
        var fields = ["key": key, "other": other]
        fields["zero"] = zero
        fields["one"] = one
        fields["two"] = two
        fields["few"] = few
        fields["many"] = many
        return fields
    }
}

func run(_ input: [String: Any]) -> Any {
    let operation = input["op"] as? String ?? "encode"
    let original: Localization
    if operation == "decode" {
        let wire = try! JSONSerialization.data(withJSONObject: input["wire"]!)
        original = try! JSONDecoder().decode(Localization.self, from: wire)
    } else {
        original = makePack(version: input["version"] as! Int32, entries: input["entries"] as! [[String: String]])
    }
    switch operation {
    case "same":
        return ["equal": original == original]
    case "compare":
        let other = makePack(version: input["otherVersion"] as! Int32, entries: (input["otherEntries"] as? [[String: String]]) ?? (input["entries"] as! [[String: String]]))
        return ["equal": original == other]
    case "encode", "decode":
        let data = try! JSONEncoder().encode(original)
        let decoded = try! JSONDecoder().decode(Localization.self, from: data)
        return [
            "version": decoded.version, "keys": decoded.entries.map(\.key), "entries": decoded.entries.map(describe),
            "wire": try! JSONSerialization.jsonObject(with: data), "equal": decoded == original
        ] as [String: Any]
    default:
        preconditionFailure("Unknown string pack fixture operation")
    }
}
