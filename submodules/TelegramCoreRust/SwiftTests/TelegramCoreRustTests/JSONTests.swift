import Foundation
import XCTest
@testable import TelegramCore

final class JSONTests: XCTestCase {
    func testFoundationConversion() throws {
        let operations = ["string", "data", "dictionary", "dictionaryLiteral", "arrayLiteral"]
        try replay("json", where: { operations.contains($0["operation"] as? String ?? "") }, evaluate: observeFoundationConversion)
    }

    func observeFoundationConversion(_ input: [String: Any]) throws -> Any {
        let value: JSON?
        switch input["operation"] as? String {
        case "string":
            value = JSON(string: try XCTUnwrap(input["text"] as? String))
        case "data":
            let bytes = try XCTUnwrap(input["bytes"] as? [Int]).map { try XCTUnwrap(UInt8(exactly: $0)) }
            value = JSON(data: Data(bytes))
        case "dictionary":
            let fields = try XCTUnwrap(input["fields"] as? [String: Any])
            value = JSON(dictionary: fields.mapValues(fixtureValue))
        case "dictionaryLiteral":
            let fields = try XCTUnwrap(input["entries"] as? [[String: Any]])
            let entries = try fields.map { (try XCTUnwrap($0["key"] as? String), fixtureValue(try XCTUnwrap($0["value"]))) }
            value = JSON(dictionaryLiteral: entries[0], entries[1], entries[2])
        default:
            let elements = try XCTUnwrap(input["elements"] as? [Any]).map(fixtureValue)
            value = JSON(arrayLiteral: elements[0], elements[1], elements[2])
        }
        guard let value else { return ["accepted": false] }
        return ["accepted": true, "value": try serializedValue(value)] as [String: Any]
    }

    func testTaggedCodableValuesAndCodingKeys() throws {
        try replay("json", where: { $0["operation"] as? String == "codec" || $0["operation"] as? String == "codingKey" }, evaluate: observeTaggedCodableValuesAndCodingKeys)
    }

    func observeTaggedCodableValuesAndCodingKeys(_ input: [String: Any]) throws -> Any {
        if input["operation"] as? String == "codingKey" {
            let string = try XCTUnwrap(input["string"] as? String)
            let labeled = try XCTUnwrap(StringCodingKey(stringValue: string))
            let unlabeled = StringCodingKey(string)
            let integer = StringCodingKey(intValue: try XCTUnwrap(input["integer"] as? Int))
            return ["labeled": labeled.stringValue, "unlabeled": unlabeled.stringValue,
                    "hasInteger": labeled.intValue != nil, "acceptsInteger": integer != nil] as [String: Any]
        }
        guard let value = try taggedValue(input) else { return ["accepted": false] }
        let encoded = try JSONEncoder().encode(value)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let roundTrip = try JSONDecoder().decode(JSON.self, from: encoded)
        return ["accepted": true, "value": try serializedValue(value),
                "tag": try XCTUnwrap(fields["r"]), "roundTrip": roundTrip == value] as [String: Any]
    }

    func testCollectionAndLookup() throws {
        let operations = ["lookup", "collect", "nullIndex"]
        try replay("json", where: { operations.contains($0["operation"] as? String ?? "") }, evaluate: observeCollectionAndLookup)
    }

    func observeCollectionAndLookup(_ input: [String: Any]) throws -> Any {
        let value = try XCTUnwrap(taggedValue(input))
        switch input["operation"] as? String {
        case "lookup":
            let item: JSONElement?
            if let key = input["key"] as? String {
                item = value[key]
            } else {
                let index = try XCTUnwrap(input["index"] as? Int)
                item = value[index]
            }
            guard let item else { return ["found": false] }
            return ["found": true, "value": item as Any] as [String: Any]
        case "collect":
            var entries = try value.map { (key: $0.0, value: try serializedValue($0.1)) }
            if case .dictionary = value { entries.sort { $0.key < $1.key } }
            return entries.map { ["key": $0.key, "value": $0.value] as [String: Any] }
        default:
            let (key, item) = value[JSON.Index.null]
            return ["key": key, "value": try serializedValue(item), "nextIsNull": value.index(after: .null) == .null,
                    "sameAsStart": JSON.Index.null == value.startIndex] as [String: Any]
        }
    }

    private func taggedValue(_ input: [String: Any]) throws -> JSON? {
        let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(input["tagged"]))
        return try? JSONDecoder().decode(JSON.self, from: data)
    }

    private func serializedValue(_ value: JSON) throws -> Any {
        let text = try XCTUnwrap(JSON.array([value]).string)
        let array = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any])
        return try XCTUnwrap(array.first)
    }

    private func fixtureValue(_ value: Any) -> Any {
        if let fields = value as? [String: Any] {
            switch fields["fixtureType"] as? String {
            case "unsupported": return Date(timeIntervalSince1970: 0)
            case "bool": return fields["value"] as! Bool
            case "double": return fields["value"] as! Double
            case "int64": return Int64(fields["value"] as! String)!
            case "uint64": return UInt64(fields["value"] as! String)!
            default: return fields.mapValues(fixtureValue)
            }
        }
        if let array = value as? [Any] { return array.map(fixtureValue) }
        return value
    }
}
