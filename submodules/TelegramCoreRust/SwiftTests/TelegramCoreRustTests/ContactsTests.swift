import XCTest
@testable import TelegramCore

private func fixtureContact(_ input: [String: Any]) throws -> DeviceContact {
    let numbers = try XCTUnwrap(input["numbers"] as? [[String: String]]).map { fields in
        let normalized = DeviceContactNormalizedPhoneNumber(rawValue: try XCTUnwrap(fields["normalized"]))
        let number = DeviceContactPhoneNumberValue(plain: try XCTUnwrap(fields["plain"]), normalized: normalized)
        return DeviceContactPhoneNumber(label: try XCTUnwrap(fields["label"]), number: number)
    }
    return DeviceContact(
        id: try XCTUnwrap(input["id"] as? String),
        firstName: try XCTUnwrap(input["firstName"] as? String),
        lastName: try XCTUnwrap(input["lastName"] as? String),
        phoneNumbers: numbers
    )
}

final class ContactsTests: XCTestCase {
    func testDeviceContactValues() throws {
        try replay("contacts") { input in
            for pair in input["labeledPairs"] as? [[[String: String]]] ?? [] {
                XCTAssertEqual(pair.count, 2)
            }
            return try observeContacts(input)
        }
    }
}

func observeContacts(_ input: [String: Any]) throws -> Any {
    if let strings = input["rawNumbers"] as? [String] {
        let numbers = strings.map(DeviceContactNormalizedPhoneNumber.init(rawValue:))
        return ["rawValues": numbers.map(\.rawValue), "distinct": Set(numbers).count] as [String: Any]
    }
    if let pairs = input["labeledPairs"] as? [[[String: String]]] {
        return try pairs.map { pair in
            guard pair.count == 2 else { throw CocoaError(.fileReadCorruptFile) }
            let numbers = try pair.map { fields in
                PhoneNumberWithLabel(label: try XCTUnwrap(fields["label"]), number: try XCTUnwrap(fields["number"]))
            }
            return numbers[0] == numbers[1]
        }
    }
    let fields = try XCTUnwrap(input["contact"] as? [String: Any])
    let original = try fixtureContact(fields)
    return try XCTUnwrap(input["changes"] as? [[String: Any]]).map { changes in
        let changed = try fixtureContact(fields.merging(changes, uniquingKeysWith: { _, new in new }))
        return original == changed
    }
}
