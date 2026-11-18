import XCTest
import TelegramCore
import AccountContext

// A contact's "Telegram" URL (https://t.me/@id<n>) comes from the address book, which anyone can fill: every contacts
// sync parses it and stores the id, so an id with no Int64 form must be dropped at parse time.
final class ContactReferenceParsingTests: XCTestCase {
    func testKeepsAPositiveUserId() {
        let peerId = parseAppSpecificContactReference("https://t.me/@id123")
        XCTAssertEqual(peerId?.namespace, Namespaces.Peer.CloudUser)
        XCTAssertEqual(peerId?.id._internalGetInt64Value(), 123)
        XCTAssertNotNil(peerId?.toInt64())
    }

    func testRoundTripsTheValueTheAppWrites() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(5000000000))
        XCTAssertEqual(parseAppSpecificContactReference(DeviceContactUrlData(appProfile: peerId).value), peerId)
    }

    // A negative user id that does not fit Int32 has no Int64 form, which storing the reference would trap on.
    func testRejectsNonPositiveIds() {
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/@id-5000000000"))
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/@id-1"))
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/@id0"))
    }

    func testRejectsOtherValues() {
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/@idx"))
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/durov"))
        XCTAssertNil(parseAppSpecificContactReference("https://t.me/@id99999999999999999999"))
    }
}
