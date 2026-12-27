import Foundation
import XCTest
@testable import TelegramCore

private final class FixtureLocator {}

func replay(_ name: String, where accepts: ([String: Any]) -> Bool = { _ in true }, evaluate: ([String: Any]) throws -> Any) throws {
    #if SWIFT_PACKAGE
    let bundle = Bundle.module
    let folder = "Fixtures"
    #else
    let bundle = Bundle(for: FixtureLocator.self)
    let folder = "SwiftTests/TelegramCoreRustTests/Fixtures"
    #endif
    let url = try XCTUnwrap(bundle.url(forResource: "cases", withExtension: "jsonl", subdirectory: "\(folder)/\(name)"))
    var ids = Set<String>()
    for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
        let row = try XCTUnwrap(object as? [String: Any])
        let id = try XCTUnwrap(row["id"] as? String)
        let input = try XCTUnwrap(row["input"] as? [String: Any])
        guard accepts(input) else { continue }
        XCTAssertTrue(ids.insert(id).inserted, id)
        let actual = try evaluate(input)
        let expected = try XCTUnwrap(row["expected"])
        func serialized(_ value: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)
            return String(decoding: data, as: UTF8.self)
        }
        XCTAssertEqual(try serialized(actual), try serialized(expected), id)
    }
    XCTAssertFalse(ids.isEmpty, name)
}
