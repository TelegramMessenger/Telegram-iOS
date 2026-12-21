import Foundation
import Intents
import TelegramCore

/// The recipient of an outgoing message donation (`donateSendMessageIntent`).
///
/// The Contacts app is expected to list an app under a contact's Message button only for the
/// contacts its outgoing `INSendMessageIntent` donations name, which a `tg<peerId>` handle alone
/// does not tie to any contact card (Apple's "Implementing communication notifications"; not
/// verified on a device). So a contact's recipient carries `contactIdentifier`, the device contact
/// contact sync imported the user from, as the call donation does; no phone number is donated. The
/// handle and `customIdentifier` stay `tg<peerId>`, which is what the app reads back first when the
/// system hands the person over.
public func sendMessageIntentRecipient(
    peerId: EnginePeer.Id,
    displayTitle: String,
    nameComponents: PersonNameComponents,
    image: INImage?,
    localContactIdentifier: String?
) -> INPerson {
    let customIdentifier = "tg\(peerId.toInt64())"
    let handle = INPersonHandle(value: customIdentifier, type: .unknown)
    return INPerson(
        personHandle: handle,
        nameComponents: nameComponents,
        displayName: displayTitle,
        image: image,
        contactIdentifier: localContactIdentifier,
        customIdentifier: customIdentifier
    )
}

/// One way an `INPerson` the system hands the app (a call or message intent from the Contacts
/// app, Siri, the call history or a share suggestion) can name a Telegram user.
public enum IntentPersonPeerReference: Equatable {
    /// A device contact: the user contact sync imported it as.
    case localContact(String)
    /// The peer itself.
    case peer(EnginePeer.Id)
    /// A phone number, as digits with an optional leading "+": the contact with that number.
    case phoneNumber(String)
}

/// The ways `person` names a user, strongest first: its device contact, the `tg<peerId>` this
/// app gave it, a bare peer id handle (CallKit's generic handle), then its phone-number handle.
/// `preferringPeer` puts the peer ids first, for a message, whose donated recipient names its
/// chat exactly. The app takes the first one that resolves.
public func intentPersonPeerReferences(_ person: INPerson, preferringPeer: Bool = false) -> [IntentPersonPeerReference] {
    var result: [IntentPersonPeerReference] = []
    if let contactIdentifier = person.contactIdentifier, !contactIdentifier.isEmpty {
        result.append(.localContact(contactIdentifier))
    }
    if let customIdentifier = person.customIdentifier, customIdentifier.hasPrefix("tg"), let value = Int64(customIdentifier.dropFirst(2)) {
        result.append(.peer(EnginePeer.Id(value)))
    }
    if let handle = person.personHandle, let value = handle.value {
        switch handle.type {
        case .unknown:
            if let value = Int64(value) {
                result.append(.peer(EnginePeer.Id(value)))
            }
        case .phoneNumber:
            let phoneNumber = cleanIntentPhoneNumber(value)
            if !phoneNumber.isEmpty {
                result.append(.phoneNumber(phoneNumber))
            }
        default:
            break
        }
    }
    if preferringPeer {
        let peers = result.filter { reference in
            if case .peer = reference {
                return true
            } else {
                return false
            }
        }
        result = peers + result.filter { !peers.contains($0) }
    }
    return result
}

/// Digits only, keeping a leading "+".
func cleanIntentPhoneNumber(_ text: String) -> String {
    var result = ""
    for c in text {
        if c == "+" {
            if result.isEmpty {
                result += String(c)
            }
        } else if c >= "0" && c <= "9" {
            result += String(c)
        }
    }
    return result
}

/// Whether two phone numbers are the same: equal when shorter than ten digits, otherwise by
/// their last ten digits, so a number saved with or without its country code still matches.
public func intentPhoneNumbersMatch(_ lhs: String, _ rhs: String) -> Bool {
    if lhs.count < 10 && lhs.count == rhs.count {
        return lhs == rhs
    } else if lhs.count >= 10 && rhs.count >= 10 && lhs.suffix(10) == rhs.suffix(10) {
        return true
    } else {
        return false
    }
}
