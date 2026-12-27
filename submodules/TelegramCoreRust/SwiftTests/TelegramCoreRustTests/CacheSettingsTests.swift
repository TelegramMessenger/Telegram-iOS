import Foundation
import Postbox
import XCTest
@testable import TelegramCore

private let categoriesField = "categoryStorageTimeoutJson"
private let exceptionsField = "peerStorageTimeoutExceptionsJson"

private func cacheDecode<T: Decodable>(_ type: T.Type, _ input: [String: Any], field: String) throws -> T {
    var stored = input["stored"] as? [String: Any] ?? [:]
    if let text = input["payloadText"] as? String {
        stored[field] = Data(text.utf8).base64EncodedString()
    } else if let payload = input["payload"] {
        let wirePayload: Any
        if field == exceptionsField, let items = payload as? [[String: Any]] {
            wirePayload = items.map { item -> [String: Any] in
                var result = item
                if let id = item["peer"] as? String, let integer = Int64(id) {
                    result.removeValue(forKey: "peer")
                    result["key"] = ["iv": integer]
                }
                return result
            }
        } else {
            wirePayload = payload
        }
        stored[field] = try JSONSerialization.data(withJSONObject: wirePayload).base64EncodedString()
    }
    return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: stored))
}

private func cacheFields<T: Encodable>(_ value: T, field: String) throws -> [String: Any] {
    let encoded = try JSONEncoder().encode(value)
    var stored = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    if let text = stored[field] as? String {
        let items = try JSONSerialization.jsonObject(with: Data(base64Encoded: text)!) as! [[String: Any]]
        if field == categoriesField {
            stored[field] = items.sorted { ($0["key"] as! String) < ($1["key"] as! String) }
        } else {
            stored[field] = items.map { item -> [String: Any] in
                let key = item["key"] as! [String: Any]
                return ["peer": (key["iv"] as! NSNumber).stringValue, "value": item["value"]!]
            }
        }
    }
    return stored
}

private func observeCacheSettings(_ input: [String: Any]) throws -> Any {
    do {
        switch input["operation"] as? String {
        case "global":
            var settings = try (input["defaults"] as? Bool == true ? CacheStorageSettings.defaultSettings : cacheDecode(CacheStorageSettings.self, input, field: categoriesField))
            if let update = input["update"] as? [String: Any] {
                if let timeout = update["timeout"] as? Int32 { settings.defaultCacheStorageTimeout = timeout }
                if let limit = update["limit"] as? Int32 { settings.defaultCacheStorageLimitGigabytes = limit }
                if let categories = update["categories"] as? [String: Int32] {
                    for (key, value) in categories {
                        settings.categoryStorageTimeout[CacheStorageSettings.PeerStorageCategory(rawValue: key)!] = value
                    }
                }
            }
            return try cacheFields(settings, field: categoriesField)
        case "account":
            var settings = try (input["defaults"] as? Bool == true ? AccountSpecificCacheStorageSettings.defaultSettings : cacheDecode(AccountSpecificCacheStorageSettings.self, input, field: exceptionsField))
            if let updates = input["append"] as? [[String: Any]] {
                settings.peerStorageTimeoutExceptions.append(contentsOf: updates.map { entry in
                    .init(key: PeerId(Int64(entry["peer"] as! String)!), value: entry["value"] as! Int32)
                })
            }
            return try cacheFields(settings, field: exceptionsField)
        default:
            preconditionFailure("Unknown cache settings operation")
        }
    } catch DecodingError.typeMismatch(_, _) {
        return ["error": "typeMismatch"]
    } catch DecodingError.dataCorrupted(_) {
        return ["error": "dataCorrupted"]
    }
}

final class CacheSettingsTests: XCTestCase {
    func testCacheSettingsPersistence() throws {
        try replay("cache-settings", evaluate: observeCacheSettings)
    }

    func testPostboxPreferenceEntriesKeepGlobalAndAccountUpdates() throws {
        var global = CacheStorageSettings.defaultSettings
        global.defaultCacheStorageTimeout = 86_400
        global.defaultCacheStorageLimitGigabytes = 6
        global.categoryStorageTimeout[.channels] = 300
        var account = AccountSpecificCacheStorageSettings.defaultSettings
        account.peerStorageTimeoutExceptions.append(.init(key: PeerId(21), value: 40))
        account.peerStorageTimeoutExceptions.append(.init(key: PeerId(21), value: 70))

        let globalEntry = try XCTUnwrap(PreferencesEntry(global))
        let accountEntry = try XCTUnwrap(PreferencesEntry(account))
        let storedGlobal = try XCTUnwrap(globalEntry.get(CacheStorageSettings.self))
        let storedAccount = try XCTUnwrap(accountEntry.get(AccountSpecificCacheStorageSettings.self))

        XCTAssertEqual(storedGlobal.defaultCacheStorageTimeout, 86_400)
        XCTAssertEqual(storedGlobal.defaultCacheStorageLimitGigabytes, 6)
        XCTAssertEqual(storedGlobal.categoryStorageTimeout, [.privateChats: 2147483647, .groups: 2678400, .channels: 300, .stories: 172800])
        XCTAssertEqual(storedAccount.peerStorageTimeoutExceptions.map { $0.key.toInt64() }, [21, 21])
        XCTAssertEqual(storedAccount.peerStorageTimeoutExceptions.map(\.value), [40, 70])
        XCTAssertNil(PreferencesEntry(data: Data()).get(CacheStorageSettings.self))
        XCTAssertNil(PreferencesEntry(data: Data()).get(AccountSpecificCacheStorageSettings.self))
    }
}
