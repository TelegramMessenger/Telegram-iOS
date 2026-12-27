import XCTest
@testable import TelegramCore

private func privacyStoredInput(_ value: [String: Any]) -> [String: Any] {
    var stored = value
    if let stars = value["stars"] as? String, let amount = Int64(stars) {
        stored["stars"] = amount
    }
    return stored
}

private func privacyStoredObject<T: Encodable>(_ value: T) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func privacyDecode<T: Decodable>(_ type: T.Type, _ stored: [String: Any]) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: stored))
}

private func privacyCanonicalRecord(_ record: [String: Any]) -> [String: Any] {
    var result = record
    if let amount = record["stars"] as? NSNumber {
        result["stars"] = String(amount.int64Value)
    }
    return result
}

private func privacyResult(_ privacy: GlobalPrivacySettings.NonContactChatsPrivacy) throws -> [String: Any] {
    let stored = privacyCanonicalRecord(try privacyStoredObject(privacy))
    switch privacy {
    case .everybody: return ["mode": "everybody", "stored": stored]
    case .requirePremium: return ["mode": "requirePremium", "stored": stored]
    case let .paidMessages(amount):
        return ["mode": "paidMessages", "stars": String(amount.value), "nanos": amount.nanos, "stored": stored]
    }
}

final class PrivacyTests: XCTestCase {
    func testGlobalPrivacySettings() throws {
        try replay("global-privacy") { input in
            typealias ChatPrivacy = GlobalPrivacySettings.NonContactChatsPrivacy
            let stored = input["stored"] as? [String: Any] ?? [:]
            switch input["operation"] as? String {
            case "default":
                return try privacyStoredObject(GlobalPrivacySettings.default)
            case "settings":
                var settings = stored
                settings["nonContactChatsPrivacy"] = privacyStoredInput(try XCTUnwrap(stored["nonContactChatsPrivacy"] as? [String: Any]))
                var result = try privacyStoredObject(privacyDecode(GlobalPrivacySettings.self, settings))
                result["nonContactChatsPrivacy"] = privacyCanonicalRecord(try XCTUnwrap(result["nonContactChatsPrivacy"] as? [String: Any]))
                return result
            case "privacy":
                do {
                    return try privacyResult(privacyDecode(ChatPrivacy.self, privacyStoredInput(stored)))
                } catch DecodingError.typeMismatch(_, _) {
                    return ["error": "typeMismatch"]
                }
            case "paidRoundTrip":
                let stars = try XCTUnwrap((input["stars"] as? String).flatMap { Int64($0) })
                let nanos = try XCTUnwrap(input["nanos"] as? Int32)
                let record = try privacyStoredObject(ChatPrivacy.paidMessages(StarsAmount(value: stars, nanos: nanos)))
                return try privacyResult(privacyDecode(ChatPrivacy.self, record))
            case "giftWireFlags":
                let gifts = TelegramDisallowedGifts(apiDisallowedGifts: (input["flags"] as? Int32).map { .disallowedGiftsSettings(.init(flags: $0)) })
                return try privacyStoredObject(gifts)
            case "giftStoredFlags":
                return try privacyStoredObject(privacyDecode(TelegramDisallowedGifts.self, stored))
            case "giftDefaults":
                return ["empty": TelegramDisallowedGifts().rawValue, "all": TelegramDisallowedGifts.All.rawValue]
            default:
                XCTFail("Unknown global privacy operation")
                return NSNull()
            }
        }
    }
}
