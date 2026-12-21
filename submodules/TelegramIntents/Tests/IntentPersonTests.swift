import Foundation
import XCTest
import Intents
import TelegramCore
@testable import TelegramIntents

/// The person an outgoing message donation names, and how a person handed back by the system
/// (the Contacts app's Message and Call buttons, Siri, the share sheet) finds its chat.
///
/// A contact's donated recipient carries its device contact (`contactIdentifier`), as the call
/// donation does, so that the contact card can offer Telegram under Message (#347); no phone
/// number is donated.
final class IntentPersonTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1001))

    private func nameComponents() -> PersonNameComponents {
        var components = PersonNameComponents()
        components.givenName = "Kate"
        components.familyName = "Bell"
        return components
    }

    private func recipient(localContactIdentifier: String?) -> INPerson {
        return sendMessageIntentRecipient(
            peerId: self.peerId,
            displayTitle: "Kate Bell",
            nameComponents: self.nameComponents(),
            image: nil,
            localContactIdentifier: localContactIdentifier
        )
    }

    // MARK: - Donated recipient

    func testRecipientNamesItsDeviceContactAndKeepsItsTelegramHandle() {
        let person = self.recipient(localContactIdentifier: "ABC-123")

        XCTAssertEqual(person.personHandle?.type, .unknown)
        XCTAssertEqual(person.personHandle?.value, "tg\(self.peerId.toInt64())")
        XCTAssertEqual(person.contactIdentifier, "ABC-123")
        XCTAssertEqual(person.customIdentifier, "tg\(self.peerId.toInt64())")
        XCTAssertEqual(person.displayName, "Kate Bell")
    }

    func testRecipientWithoutADeviceContactIsTheTelegramHandleAlone() {
        let person = self.recipient(localContactIdentifier: nil)

        XCTAssertEqual(person.personHandle?.type, .unknown)
        XCTAssertEqual(person.personHandle?.value, "tg\(self.peerId.toInt64())")
        XCTAssertNil(person.contactIdentifier)
        XCTAssertEqual(person.customIdentifier, "tg\(self.peerId.toInt64())")
    }

    // MARK: - Person handed back

    func testDonatedRecipientNamesItsDeviceContactThenItsPeer() {
        let person = self.recipient(localContactIdentifier: "ABC-123")

        XCTAssertEqual(intentPersonPeerReferences(person), [
            .localContact("ABC-123"),
            .peer(self.peerId)
        ])
    }

    /// A message names its chat by the peer first: the device contact may have been imported as
    /// someone else since the donation.
    func testMessageRecipientNamesItsPeerFirst() {
        let person = self.recipient(localContactIdentifier: "ABC-123")

        XCTAssertEqual(intentPersonPeerReferences(person, preferringPeer: true), [
            .peer(self.peerId),
            .localContact("ABC-123")
        ])
    }

    func testContactCardPersonIsResolvedByItsContactThenItsNumber() {
        let person = INPerson(personHandle: INPersonHandle(value: "+1 (555) 564-8583", type: .phoneNumber), nameComponents: nil, displayName: "Kate Bell", image: nil, contactIdentifier: "ABC-123", customIdentifier: nil)

        XCTAssertEqual(intentPersonPeerReferences(person), [
            .localContact("ABC-123"),
            .phoneNumber("+15555648583")
        ])
    }

    func testCallKitGenericHandleIsAPeerId() {
        let person = INPerson(personHandle: INPersonHandle(value: "\(self.peerId.toInt64())", type: .unknown), nameComponents: nil, displayName: nil, image: nil, contactIdentifier: nil, customIdentifier: nil)

        XCTAssertEqual(intentPersonPeerReferences(person), [.peer(self.peerId)])
    }

    func testUnusableIdentifiersNameNothing() {
        let person = INPerson(personHandle: INPersonHandle(value: "kate-bell@mac.com", type: .emailAddress), nameComponents: nil, displayName: nil, image: nil, contactIdentifier: "", customIdentifier: "device-contact-42")

        XCTAssertEqual(intentPersonPeerReferences(person), [])
    }

    // MARK: - Phone numbers

    func testPhoneNumbersMatchByTheirLastTenDigits() {
        XCTAssertTrue(intentPhoneNumbersMatch("+15555648583", "15555648583"))
        XCTAssertTrue(intentPhoneNumbersMatch("5555648583", "15555648583"))
        XCTAssertFalse(intentPhoneNumbersMatch("+15555648584", "15555648583"))
    }

    func testShortPhoneNumbersMatchOnlyWhenEqual() {
        XCTAssertTrue(intentPhoneNumbersMatch("123456", "123456"))
        XCTAssertFalse(intentPhoneNumbersMatch("123456", "1123456"))
        XCTAssertFalse(intentPhoneNumbersMatch("123456789", "0123456789"))
    }
}
