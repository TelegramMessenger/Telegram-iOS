#if RUST_REFERENCE
import Foundation
import TelegramApi
@testable import TelegramCore

private func jsonDescribe(_ value: JSON) -> Any {
    switch value {
    case .null: return ["null"]
    case let .number(number): return ["number", number]
    case let .string(string): return ["string", string]
    case let .bool(bool): return ["bool", bool]
    case let .array(array): return ["array", array.map(jsonDescribe)] as [Any]
    case let .dictionary(dictionary): return ["dictionary", dictionary.mapValues(jsonDescribe)] as [Any]
    }
}

private func jsonTyped(_ spec: [Any]) throws -> Any {
    guard let type = spec.first as? String else { throw CocoaError(.fileReadCorruptFile) }
    if type == "null" {
        return NSNull()
    }
    if type == "string", let value = spec[1] as? String {
        return value
    }
    guard let number = spec[1] as? NSNumber else { throw CocoaError(.fileReadCorruptFile) }
    switch type {
    case "int": return number.intValue
    case "int8": return number.int8Value
    case "int16": return number.int16Value
    case "int32": return number.int32Value
    case "int64": return number.int64Value
    case "uint": return number.uintValue
    case "uint8": return number.uint8Value
    case "uint16": return number.uint16Value
    case "uint32": return number.uint32Value
    case "uint64": return number.uint64Value
    case "double": return number.doubleValue
    case "bool": return number.boolValue
    default: throw CocoaError(.featureUnsupported)
    }
}

private func jsonData(_ value: Any?) throws -> Data {
    guard let string = value as? String else { throw CocoaError(.fileReadCorruptFile) }
    var data = Data()
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        guard let byte = UInt8(string[index ..< next], radix: 16) else { throw CocoaError(.fileReadCorruptFile) }
        data.append(byte)
        index = next
    }
    return data
}

private func jsonBuild(_ spec: [Any]) throws -> JSON {
    switch spec.first as? String {
    case "null": return .null
    case "number": return .number(try jsonTyped(["double", spec[1]]) as? Double ?? 0)
    case "string": return .string(try jsonTyped(spec) as? String ?? "")
    case "bool": return .bool(try jsonTyped(spec) as? Bool ?? false)
    case "array": return .array(try (spec[1] as? [[Any]] ?? []).map(jsonBuild))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func jsonWire(_ value: JSON) -> Any {
    guard let result = apiJson(value) else { return NSNull() }
    let buffer = Buffer()
    result.serialize(buffer, true)
    return buffer.makeData().map { String(format: "%02x", $0) }.joined()
}

func observeLinkedInputJson(_ input: [String: Any]) throws -> Any {
    switch input["op"] as? String {
    case "typed":
        guard let specs = input["values"] as? [[Any]] else { throw CocoaError(.fileReadCorruptFile) }
        return try specs.map { spec -> Any in
            let value = try jsonTyped(spec)
            let array = JSON(arrayLiteral: value)
            let dictionary = JSON(dictionaryLiteral: ("k", value))
            return [jsonDescribe(array), jsonDescribe(dictionary)]
        }
    case "fromApi":
        guard let value = Api.parse(Buffer(data: try jsonData(input["data"]))) as? Api.JSONValue else { return "unparsed" }
        return JSON(apiJson: value).map(jsonDescribe) ?? NSNull()
    case "toApi":
        guard let text = input["text"] as? String, let value = JSON(string: text) else { return "unparsed" }
        return jsonWire(value)
    case "treeToApi":
        guard let tree = input["tree"] as? [Any] else { throw CocoaError(.fileReadCorruptFile) }
        return jsonWire(try jsonBuild(tree))
    case "lookup":
        guard let text = input["text"] as? String, let value = JSON(string: text), let keys = input["keys"] as? [Any] else { return "unparsed" }
        return keys.map { key -> Any in
            let element: JSONElement?
            if let index = key as? Int {
                element = value[index]
            } else {
                element = value[key as? String ?? ""]
            }
            return element.map { $0 as Any } ?? "missing"
        }
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
