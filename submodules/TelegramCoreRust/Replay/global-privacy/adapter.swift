public struct StarsAmount: Equatable {
    public let value: Int64
    public let nanos: Int32
}

enum Api {
    enum DisallowedGiftsSettings {
        struct Fields {
            let flags: Int32
        }

        case disallowedGiftsSettings(Fields)
    }
}

private func storedPrivacyInput(_ value: [String: Any]) -> [String: Any] {
    var stored = value
    if let stars = value["stars"] as? String, let integer = Int64(stars) {
        stored["stars"] = integer
    }
    return stored
}

private func storedObject<T: Encodable>(_ value: T) -> [String: Any] {
    let data = try! JSONEncoder().encode(value)
    return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
}

private func canonicalStoredPrivacy(_ stored: [String: Any]) -> [String: Any] {
    var result = stored
    if let stars = stored["stars"] as? NSNumber {
        result["stars"] = String(stars.int64Value)
    }
    return result
}

private func privacySnapshot(_ privacy: GlobalPrivacySettings.NonContactChatsPrivacy) -> [String: Any] {
    let stored = canonicalStoredPrivacy(storedObject(privacy))
    switch privacy {
    case .everybody:
        return ["mode": "everybody", "stored": stored]
    case .requirePremium:
        return ["mode": "requirePremium", "stored": stored]
    case let .paidMessages(amount):
        return ["mode": "paidMessages", "stars": String(amount.value), "nanos": amount.nanos, "stored": stored]
    }
}

private func decodeStored<T: Decodable>(_ type: T.Type, from stored: [String: Any]) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: stored)
    return try JSONDecoder().decode(type, from: data)
}

func run(_ x: [String: Any]) -> Any {
    switch x["operation"] as! String {
    case "default":
        return storedObject(GlobalPrivacySettings.default)
    case "settings":
        var stored = x["stored"] as! [String: Any]
        if let privacy = stored["nonContactChatsPrivacy"] as? [String: Any] {
            stored["nonContactChatsPrivacy"] = storedPrivacyInput(privacy)
        }
        let settings = try! decodeStored(GlobalPrivacySettings.self, from: stored)
        var result = storedObject(settings)
        result["nonContactChatsPrivacy"] = canonicalStoredPrivacy(result["nonContactChatsPrivacy"] as! [String: Any])
        return result
    case "privacy":
        let stored = storedPrivacyInput(x["stored"] as! [String: Any])
        do {
            return privacySnapshot(try decodeStored(GlobalPrivacySettings.NonContactChatsPrivacy.self, from: stored))
        } catch DecodingError.typeMismatch(_, _) {
            return ["error": "typeMismatch"]
        } catch {
            preconditionFailure(String(describing: error))
        }
    case "paidRoundTrip":
        let value = Int64(x["stars"] as! String)!
        let amount = StarsAmount(value: value, nanos: x["nanos"] as! Int32)
        let stored = storedObject(GlobalPrivacySettings.NonContactChatsPrivacy.paidMessages(amount))
        return privacySnapshot(try! decodeStored(GlobalPrivacySettings.NonContactChatsPrivacy.self, from: stored))
    case "giftWireFlags":
        let apiSettings = (x["flags"] as? Int32).map { Api.DisallowedGiftsSettings.disallowedGiftsSettings(.init(flags: $0)) }
        return storedObject(TelegramDisallowedGifts(apiDisallowedGifts: apiSettings))
    case "giftStoredFlags":
        return storedObject(try! decodeStored(TelegramDisallowedGifts.self, from: x["stored"] as! [String: Any]))
    case "giftDefaults":
        return ["empty": TelegramDisallowedGifts().rawValue, "all": TelegramDisallowedGifts.All.rawValue]
    default:
        preconditionFailure("Unknown global privacy operation")
    }
}
