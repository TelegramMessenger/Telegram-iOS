import Foundation
import XCTest
@testable import TelegramCore

final class ProxyTests: XCTestCase {
    func testProxySettingsPersistenceAndSelection() throws {
        try replay("proxy-settings", where: { $0["operation"] as? String != "update" }, evaluate: observeProxySettingsPersistenceAndSelection)
    }

    func observeProxySettingsPersistenceAndSelection(_ input: [String: Any]) throws -> Any {
        let operation = try XCTUnwrap(input["operation"] as? String)
        let data = try JSONSerialization.data(withJSONObject: input["value"] ?? [:])
        let decoder = JSONDecoder()
        do {
            switch operation {
            case "distinct":
                return Set(try decoder.decode([ProxyServerSettings].self, from: data)).count
            case "default":
                return try self.snapshot(.defaultSettings)
            case "connection":
                return try self.encodedJSON(decoder.decode(ProxyServerConnection.self, from: data))
            case "server":
                let server = try decoder.decode(ProxyServerSettings.self, from: data)
                return ["encoded": try self.encodedJSON(server), "webAddress": server.webProxyAddress.map { $0 as Any } ?? NSNull()]
            case "settings":
                return try self.snapshot(decoder.decode(ProxySettings.self, from: data))
            default:
                XCTFail("Unexpected proxy fixture operation: \(operation)")
                return NSNull()
            }
        } catch let error as DecodingError {
            switch error {
            case .keyNotFound: return ["error": "keyNotFound"]
            case .typeMismatch: return ["error": "typeMismatch"]
            case .valueNotFound: return ["error": "valueNotFound"]
            case .dataCorrupted: return ["error": "dataCorrupted"]
            @unknown default: throw error
            }
        }
    }

    private func snapshot(_ settings: ProxySettings) throws -> [String: Any] {
        let effective = try settings.effectiveActiveServer.map { try self.encodedJSON($0) } ?? NSNull()
        return ["encoded": try self.encodedJSON(settings), "effective": effective]
    }

    private func encodedJSON<Value: Encodable>(_ value: Value) throws -> Any {
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
}
