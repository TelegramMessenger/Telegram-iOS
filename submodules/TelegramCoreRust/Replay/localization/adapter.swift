private func decode(_ input: Any) throws -> CountriesList {
    let data = try JSONSerialization.data(withJSONObject: input, options: .fragmentsAllowed)
    return try JSONDecoder().decode(CountriesList.self, from: data)
}

private func construct(_ input: [String: Any]) -> CountriesList {
    let countries = (input["countries"] as! [[String: Any]]).map { fields in
        let codes = (fields["codes"] as! [[String: Any]]).map { code in
            Country.CountryCode(code: code["code"] as! String, prefixes: code["prefixes"] as! [String], patterns: code["patterns"] as! [String])
        }
        return Country(id: fields["id"] as! String, name: fields["name"] as! String, localizedName: fields["localizedName"] as? String, countryCodes: codes, hidden: fields["hidden"] as! Bool)
    }
    return CountriesList(countries: countries, hash: input["cacheHash"] as! Int32)
}

func run(_ input: [String: Any]) -> Any {
    do {
        let operation = input["op"] as? String ?? "codec"
        switch operation {
        case "codec", "construct":
            let value: CountriesList
            if operation == "construct" {
                value = construct(input)
            } else {
                value = try decode(input["record"]!)
            }
            let encoded = try JSONEncoder().encode(value)
            let decoded = try JSONDecoder().decode(CountriesList.self, from: encoded)
            return ["accepted": true, "encoded": try JSONSerialization.jsonObject(with: encoded), "roundTrip": decoded == value] as [String: Any]
        case "compare":
            let left = try decode(input["left"]!)
            let right = try decode(input["right"]!)
            return ["equal": left == right]
        default:
            preconditionFailure("Unknown country list fixture operation")
        }
    } catch {
        return ["accepted": false]
    }
}
