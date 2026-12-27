import XCTest
@testable import TelegramCore

final class LocalizationTests: XCTestCase {
    func testCountryListPersistenceAndEquality() throws {
        try replay("localization", evaluate: observeCountryListPersistenceAndEquality)
    }

    func observeCountryListPersistenceAndEquality(_ input: [String: Any]) throws -> Any {
        func decode(_ field: String) throws -> CountriesList {
            let raw = try XCTUnwrap(input[field])
            let data = try JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed)
            return try JSONDecoder().decode(CountriesList.self, from: data)
        }

        do {
            let operation = input["op"] as? String ?? "codec"
            switch operation {
            case "codec", "construct":
                let original: CountriesList
                if operation == "construct" {
                    original = try self.construct(input)
                } else {
                    original = try decode("record")
                }
                let data = try JSONEncoder().encode(original)
                let restored = try JSONDecoder().decode(CountriesList.self, from: data)
                return ["accepted": true, "encoded": try JSONSerialization.jsonObject(with: data), "roundTrip": restored == original] as [String: Any]
            case "compare":
                let left = try decode("left")
                let right = try decode("right")
                return ["equal": left == right]
            default:
                XCTFail("Unknown country list fixture operation")
                return NSNull()
            }
        } catch is DecodingError {
            return ["accepted": false]
        }
    }

    private func construct(_ input: [String: Any]) throws -> CountriesList {
        let countries = try XCTUnwrap(input["countries"] as? [[String: Any]]).map { fields in
            let codes = try XCTUnwrap(fields["codes"] as? [[String: Any]]).map { code in
                Country.CountryCode(
                    code: try XCTUnwrap(code["code"] as? String),
                    prefixes: try XCTUnwrap(code["prefixes"] as? [String]),
                    patterns: try XCTUnwrap(code["patterns"] as? [String])
                )
            }
            return Country(
                id: try XCTUnwrap(fields["id"] as? String), name: try XCTUnwrap(fields["name"] as? String),
                localizedName: fields["localizedName"] as? String, countryCodes: codes,
                hidden: try XCTUnwrap(fields["hidden"] as? Bool)
            )
        }
        return CountriesList(countries: countries, hash: try XCTUnwrap(input["cacheHash"] as? Int32))
    }
}
