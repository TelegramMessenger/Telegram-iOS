public struct TelegramAccountManagerTypes {}

enum SharedDataKeys {
    static let proxySettings = "proxySettings"
}

struct PreferencesEntry {
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init<Value: Encodable>(_ value: Value) {
        self.data = try! JSONEncoder().encode(value)
    }

    func get<Value: Decodable>(_ type: Value.Type) -> Value? {
        return try? JSONDecoder().decode(type, from: self.data)
    }
}

public final class AccountManagerModifier<Types> {
    var entries: [String: PreferencesEntry] = [:]
    private(set) var writes = 0

    func updateSharedData(_ key: String, _ update: (PreferencesEntry?) -> PreferencesEntry) {
        self.entries[key] = update(self.entries[key])
        self.writes += 1
    }
}

private func decode<Value: Decodable>(_ type: Value.Type, from json: [String: Any]) throws -> Value {
    return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
}

private func encodedJSON<Value: Encodable>(_ value: Value) throws -> Any {
    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

private func settingsSnapshot(_ settings: ProxySettings) throws -> [String: Any] {
    let effective = try settings.effectiveActiveServer.map { try encodedJSON($0) } ?? NSNull()
    return ["encoded": try encodedJSON(settings), "effective": effective]
}

func run(_ x: [String: Any]) -> Any {
    do {
        switch x["operation"] as! String {
        case "distinct":
            return Set(try (x["value"] as! [[String: Any]]).map { try decode(ProxyServerSettings.self, from: $0) }).count
        case "default":
            return try settingsSnapshot(.defaultSettings)
        case "connection":
            return try encodedJSON(decode(ProxyServerConnection.self, from: x["value"] as! [String: Any]))
        case "server":
            let server = try decode(ProxyServerSettings.self, from: x["value"] as! [String: Any])
            return ["encoded": try encodedJSON(server), "webAddress": server.webProxyAddress.map { $0 as Any } ?? NSNull()]
        case "settings":
            return try settingsSnapshot(decode(ProxySettings.self, from: x["value"] as! [String: Any]))
        case "update":
            let transaction = AccountManagerModifier<TelegramAccountManagerTypes>()
            if let initial = x["initial"] as? [String: Any] {
                transaction.entries[SharedDataKeys.proxySettings] = try PreferencesEntry(data: JSONSerialization.data(withJSONObject: initial))
            }
            let changes = try (x["values"] as! [[String: Any]]).map { json in
                let replacement = try decode(ProxySettings.self, from: json)
                return updateProxySettingsInteractively(transaction: transaction) { _ in replacement }
            }
            let entry = transaction.entries[SharedDataKeys.proxySettings]!
            let encoded = try JSONSerialization.jsonObject(with: entry.data)
            return ["changes": changes, "writes": transaction.writes, "encoded": encoded] as [String: Any]
        default:
            preconditionFailure("Unknown proxy settings operation")
        }
    } catch let error as DecodingError {
        switch error {
        case .keyNotFound:
            return ["error": "keyNotFound"]
        case .typeMismatch:
            return ["error": "typeMismatch"]
        case .valueNotFound:
            return ["error": "valueNotFound"]
        case .dataCorrupted:
            return ["error": "dataCorrupted"]
        @unknown default:
            return ["error": "unknown"]
        }
    } catch {
        return ["error": "unexpected"]
    }
}
