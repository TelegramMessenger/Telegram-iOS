enum Api {
    enum PremiumGiftCodeOption {
        struct Fields {
            let flags: Int32
            let users: Int32
            let months: Int32
            let storeProduct: String?
            let storeQuantity: Int32?
            let currency: String
            let amount: Int64
        }

        case premiumGiftCodeOption(Fields)
    }
}

private func billingInput(_ fields: [String: Any]) -> [String: Any] {
    var fields = fields
    if let decimal = fields["amount"] as? String, let integer = Int64(decimal) {
        fields["amount"] = integer
    }
    return fields
}

private func billingOutput(_ fields: [String: Any]) -> [String: Any] {
    var fields = fields
    if let amount = fields["amount"] as? NSNumber {
        fields["amount"] = amount.stringValue
    }
    return fields
}

private func billingSnapshot(_ option: PremiumGiftCodeOption) -> [String: Any] {
    [
        "users": option.users, "months": option.months, "storeQuantity": option.storeQuantity,
        "currency": option.currency, "amount": String(option.amount),
        "storeProductId": option.storeProductId.map { $0 as Any } ?? NSNull()
    ]
}

private func billingJSON<Value: Encodable>(_ value: Value) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
}

private func billingReplay(_ input: [String: Any]) throws -> Any {
    var fields = input["fields"] as! [String: Any]
    let option: PremiumGiftCodeOption
    let operation = input["op"] as! String
    switch operation {
    case "api":
        option = PremiumGiftCodeOption(apiGiftCodeOption: .premiumGiftCodeOption(.init(
            flags: input["flags"] as! Int32, users: fields["users"] as! Int32, months: fields["months"] as! Int32,
            storeProduct: fields["storeProductId"] as? String, storeQuantity: fields["storeQuantity"] as? Int32,
            currency: fields["currency"] as! String, amount: Int64(fields["amount"] as! String)!
        )))
    case "stored":
        let data = try JSONSerialization.data(withJSONObject: billingInput(fields))
        option = try JSONDecoder().decode(PremiumGiftCodeOption.self, from: data)
    case "cache", "constructCache":
        if let options = fields["t"] as? [[String: Any]] { fields["t"] = options.map(billingInput) }
        let cache: CachedPremiumGiftCodeOptions
        if operation == "constructCache" {
            let data = try JSONSerialization.data(withJSONObject: fields["t"] as! [[String: Any]])
            let options = try JSONDecoder().decode([PremiumGiftCodeOption].self, from: data)
            cache = CachedPremiumGiftCodeOptions(options: options)
        } else {
            let data = try JSONSerialization.data(withJSONObject: fields)
            cache = try JSONDecoder().decode(CachedPremiumGiftCodeOptions.self, from: data)
        }
        var encoded = try billingJSON(cache)
        if let options = encoded["t"] as? [[String: Any]] { encoded["t"] = options.map(billingOutput) }
        return ["decoded": cache.options.map(billingSnapshot), "encoded": encoded] as [String: Any]
    default:
        preconditionFailure("Unknown billing replay operation")
    }
    return ["decoded": billingSnapshot(option), "encoded": billingOutput(try billingJSON(option))]
}

func run(_ input: [String: Any]) -> Any {
    do {
        return try billingReplay(input)
    } catch DecodingError.keyNotFound(let key, _) {
        return ["error": "keyNotFound", "field": key.stringValue]
    } catch DecodingError.typeMismatch(_, let context) {
        return ["error": "typeMismatch", "field": context.codingPath.last?.stringValue ?? ""]
    } catch {
        preconditionFailure("Unexpected billing replay error: \(error)")
    }
}
