import XCTest
@testable import TelegramCore

final class StarsTests: XCTestCase {
    private enum ReplayError: Error {
        case unknownOperation(String)
    }

    func testStarsAmountReplay() throws {
        try replay("stars", where: { input in
            switch input["op"] as? String {
            case "flatBuffers", "apiStars", "apiTon": return false
            default: return true
            }
        }) { input in
            func amount(_ key: String) throws -> StarsAmount {
                let fields = try XCTUnwrap(input[key] as? [String: Any])
                let value = try XCTUnwrap(Int64(try XCTUnwrap(fields["value"] as? String)))
                let nanos = try XCTUnwrap(fields["nanos"] as? Int32)
                return StarsAmount(value: value, nanos: nanos)
            }

            func fields(_ amount: StarsAmount) -> [String: Any] {
                ["value": String(amount.value), "nanos": amount.nanos]
            }

            let operation = try XCTUnwrap(input["op"] as? String)
            switch operation {
            case "add":
                return try fields(amount("lhs") + amount("rhs"))
            case "subtract":
                return try fields(amount("lhs") - amount("rhs"))
            case "zero":
                return fields(.zero)
            case "format":
                let value = try amount("amount")
                return ["stringValue": value.stringValue, "description": value.description, "totalValueBits": String(value.totalValue.bitPattern)]
            case "compare":
                let lhs = try amount("lhs")
                let rhs = try amount("rhs")
                return ["less": lhs < rhs, "reverseLess": rhs < lhs, "equal": lhs == rhs, "distinctCount": Set([lhs, rhs]).count] as [String: Any]
            case "codable":
                let data = try JSONEncoder().encode(amount("amount"))
                var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                encoded["value"] = try XCTUnwrap(encoded["value"] as? NSNumber).stringValue
                let decoded = try JSONDecoder().decode(StarsAmount.self, from: data)
                return ["encoded": encoded, "decoded": fields(decoded)]
            default:
                throw ReplayError.unknownOperation(operation)
            }
        }
    }
}
