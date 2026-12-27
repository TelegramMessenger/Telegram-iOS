import XCTest
@testable import TelegramCore

final class StringsTests: XCTestCase {
    func testLocalizationPackWireAndEquality() throws {
        try replay("strings", evaluate: observeLocalizationPackWireAndEquality)
    }

    func observeLocalizationPackWireAndEquality(_ input: [String: Any]) throws -> Any {
        let operation = input["op"] as? String ?? "encode"
        let original: Localization
        if operation == "decode" {
            let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(input["wire"]))
            original = try JSONDecoder().decode(Localization.self, from: data)
        } else {
            original = try self.makePack(version: XCTUnwrap(input["version"] as? Int32), entries: XCTUnwrap(input["entries"] as? [[String: String]]))
        }
        switch operation {
        case "same":
            return ["equal": original == original]
        case "compare":
            let entries = try XCTUnwrap((input["otherEntries"] ?? input["entries"]) as? [[String: String]])
            let other = try self.makePack(version: XCTUnwrap(input["otherVersion"] as? Int32), entries: entries)
            return ["equal": original == other]
        case "encode", "decode":
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(Localization.self, from: data)
            return [
                "version": decoded.version, "keys": decoded.entries.map(\.key), "entries": decoded.entries.map(self.describe),
                "wire": try JSONSerialization.jsonObject(with: data), "equal": decoded == original
            ] as [String: Any]
        default:
            XCTFail("Unknown string pack fixture operation")
            return NSNull()
        }
    }

    private func makePack(version: Int32, entries: [[String: String]]) throws -> Localization {
        let values: [LocalizationEntry] = try entries.map { entry in
            let key = try XCTUnwrap(entry["key"])
            if let value = entry["value"] {
                return .string(key: key, value: value)
            }
            return .pluralizedString(key: key, zero: entry["zero"], one: entry["one"], two: entry["two"], few: entry["few"], many: entry["many"], other: try XCTUnwrap(entry["other"]))
        }
        return Localization(version: version, entries: values)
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
}
