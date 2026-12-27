private struct UnsupportedFixtureValue {}

enum Api {
    enum Bool: Equatable {
        case boolTrue
        case boolFalse
    }

    struct Value<Payload> {
        let value: Payload
    }

    struct ObjectEntry {
        let key: String
        let value: JSONValue
    }

    enum JSONObjectValue {
        case jsonObjectValue(ObjectEntry)
    }

    indirect enum JSONValue {
        case jsonNull
        case jsonNumber(Value<Double>)
        case jsonString(Value<String>)
        case jsonBool(Value<Bool>)
        case jsonArray(Value<[JSONValue]>)
        case jsonObject(Value<[JSONObjectValue]>)
    }
}

private func fixtureValue(_ input: Any) -> Any {
    if let dictionary = input as? [String: Any] {
        switch dictionary["fixtureType"] as? String {
        case "unsupported":
            return UnsupportedFixtureValue()
        case "bool":
            return dictionary["value"] as! Bool
        case "double":
            return dictionary["value"] as! Double
        case "string":
            return String(dictionary["value"] as! String)
        case "int":
            return Int(dictionary["value"] as! String)!
        case "int8":
            return Int8(dictionary["value"] as! String)!
        case "int16":
            return Int16(dictionary["value"] as! String)!
        case "int32":
            return Int32(dictionary["value"] as! String)!
        case "int64":
            return Int64(dictionary["value"] as! String)!
        case "uint":
            return UInt(dictionary["value"] as! String)!
        case "uint8":
            return UInt8(dictionary["value"] as! String)!
        case "uint16":
            return UInt16(dictionary["value"] as! String)!
        case "uint32":
            return UInt32(dictionary["value"] as! String)!
        case "uint64":
            return UInt64(dictionary["value"] as! String)!
        default:
            return dictionary.mapValues(fixtureValue)
        }
    }
    if let array = input as? [Any] {
        return array.map(fixtureValue)
    }
    return input
}

private func serializedValue(_ value: JSON) -> Any {
    let text = JSON.array([value]).string!
    let array = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [Any]
    return array[0]
}

private func acceptedValue(_ value: JSON?) -> [String: Any] {
    guard let value else {
        return ["accepted": false]
    }
    return ["accepted": true, "value": serializedValue(value)]
}

private func taggedValue(_ raw: Any) -> JSON? {
    let data = try! JSONSerialization.data(withJSONObject: raw)
    return try? JSONDecoder().decode(JSON.self, from: data)
}

private func apiFixtureValue(_ tree: [String: Any]) -> Api.JSONValue {
    switch tree["kind"] as! String {
    case "null":
        return .jsonNull
    case "number":
        return .jsonNumber(.init(value: tree["value"] as! Double))
    case "string":
        return .jsonString(.init(value: tree["value"] as! String))
    case "bool":
        return .jsonBool(.init(value: (tree["value"] as! Bool) ? .boolTrue : .boolFalse))
    case "array":
        return .jsonArray(.init(value: (tree["value"] as! [[String: Any]]).map(apiFixtureValue)))
    case "object":
        let entries: [Api.JSONObjectValue] = (tree["value"] as! [[String: Any]]).map {
            .jsonObjectValue(.init(key: $0["key"] as! String, value: apiFixtureValue($0["value"] as! [String: Any])))
        }
        return .jsonObject(.init(value: entries))
    default:
        fatalError("Unknown API JSON fixture kind")
    }
}

private func apiSnapshot(_ value: Api.JSONValue) -> [String: Any] {
    switch value {
    case .jsonNull:
        return ["kind": "null"]
    case let .jsonNumber(data):
        return ["kind": "number", "value": data.value]
    case let .jsonString(data):
        return ["kind": "string", "value": data.value]
    case let .jsonBool(data):
        return ["kind": "bool", "value": data.value == .boolTrue]
    case let .jsonArray(data):
        return ["kind": "array", "value": data.value.map(apiSnapshot)]
    case let .jsonObject(data):
        let pairs = data.value.map { (entry: Api.JSONObjectValue) -> (String, [String: Any]) in
            switch entry {
            case let .jsonObjectValue(data):
                return (data.key, apiSnapshot(data.value))
            }
        }
        return ["kind": "object", "value": pairs.sorted { $0.0 < $1.0 }.map { ["key": $0.0, "value": $0.1] as [String: Any] }]
    }
}

func run(_ x: [String: Any]) -> Any {
    switch x["operation"] as! String {
    case "string":
        return acceptedValue(JSON(string: x["text"] as! String))
    case "data":
        let bytes = (x["bytes"] as! [Int]).map { UInt8($0) }
        return acceptedValue(JSON(data: Data(bytes)))
    case "dictionary":
        let fields = (x["fields"] as! [String: Any]).mapValues(fixtureValue)
        return acceptedValue(JSON(dictionary: fields))
    case "dictionaryLiteral":
        let entries = (x["entries"] as! [[String: Any]]).map {
            ($0["key"] as! String, fixtureValue($0["value"]!))
        }
        return acceptedValue(JSON(dictionaryLiteral: entries[0], entries[1], entries[2]))
    case "arrayLiteral":
        let elements = (x["elements"] as! [Any]).map(fixtureValue)
        return acceptedValue(JSON(arrayLiteral: elements[0], elements[1], elements[2]))
    case "protocolContainers":
        let elements = (x["elements"] as! [Any]).map { fixtureValue($0) as! JSONValue }
        let fields = (x["fields"] as! [String: Any]).mapValues { fixtureValue($0) as! JSONValue }
        return ["array": serializedValue(elements.jsonValue), "dictionary": serializedValue(fields.jsonValue)]
    case "nonFiniteSerialization":
        let number = (x["negative"] as! Bool) ? -Double.infinity : Double.infinity
        return ["serialized": JSON.array([.number(number)]).string != nil]
    case "codingKey":
        let string = x["string"] as! String
        let labeled = StringCodingKey(stringValue: string)!
        let unlabeled = StringCodingKey(string)
        let integer = StringCodingKey(intValue: x["integer"] as! Int)
        return ["labeled": labeled.stringValue, "unlabeled": unlabeled.stringValue,
                "hasInteger": labeled.intValue != nil, "acceptsInteger": integer != nil] as [String: Any]
    case "codec":
        guard let value = taggedValue(x["tagged"]!) else {
            return ["accepted": false]
        }
        let encoded = try! JSONEncoder().encode(value)
        let fields = try! JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        let decodedAgain = try! JSONDecoder().decode(JSON.self, from: encoded)
        return ["accepted": true, "value": serializedValue(value), "tag": fields["r"]!, "roundTrip": value == decodedAgain] as [String: Any]
    case "lookup":
        let value = taggedValue(x["tagged"]!)!
        let item: JSONElement?
        if let key = x["key"] as? String {
            item = value[key]
        } else {
            item = value[x["index"] as! Int]
        }
        guard let item else {
            return ["found": false]
        }
        return ["found": true, "value": item as Any] as [String: Any]
    case "collect":
        let value = taggedValue(x["tagged"]!)!
        let entries = value.map { key, item in
            ["key": key, "value": serializedValue(item)] as [String: Any]
        }
        if case .dictionary = value {
            return entries.sorted { ($0["key"] as! String) < ($1["key"] as! String) }
        }
        return entries
    case "nullIndex":
        let value = taggedValue(x["tagged"]!)!
        let (key, item) = value[JSON.Index.null]
        return ["key": key, "value": serializedValue(item), "nextIsNull": value.index(after: .null) == .null,
                "sameAsStart": JSON.Index.null == value.startIndex] as [String: Any]
    case "apiIn":
        return acceptedValue(JSON(apiJson: apiFixtureValue(x["tree"] as! [String: Any])))
    case "apiOut":
        let value = taggedValue(x["tagged"]!)!
        guard let result = apiJson(value) else {
            return ["accepted": false]
        }
        return ["accepted": true, "tree": apiSnapshot(result)] as [String: Any]
    default:
        fatalError("Unknown JSON replay operation")
    }
}
