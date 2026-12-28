#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

func secureidOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

func secureidHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func secureidData(_ value: Any) -> Data {
    let characters = Array(value as! String)
    return Data(stride(from: 0, to: characters.count, by: 2).map { UInt8(String(characters[$0 ... $0 + 1]), radix: 16)! })
}

func secureidOutcome<T, E>(_ signal: Signal<T, E>, _ wait: Double = 10, _ value: @escaping (T) -> Any = { _ in "value" }) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: wait) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func secureidDocument(_ reference: SecureIdVerificationDocumentReference) -> [Any] {
    switch reference {
    case let .remote(file):
        return ["remote", file.id, file.accessHash, file.size, file.datacenterId, file.timestamp, secureidHex(file.fileHash), secureidHex(file.encryptedSecret)]
    case let .uploaded(file):
        return ["uploaded", file.id, file.parts, file.md5Checksum, secureidHex(file.fileHash), secureidHex(file.encryptedSecret)]
    }
}

private func secureidDate(_ date: SecureIdDate?) -> Any {
    secureidOptional(date.map { [$0.day, $0.month, $0.year] })
}

private func secureidName(_ name: SecureIdPersonName?) -> Any {
    secureidOptional(name.map { [$0.firstName, $0.lastName, $0.middleName] })
}

private func secureidDocuments(_ identifier: String, _ expiry: SecureIdDate?, _ files: [SecureIdVerificationDocumentReference], _ translations: [SecureIdVerificationDocumentReference],
                               _ selfie: SecureIdVerificationDocumentReference?, _ front: SecureIdVerificationDocumentReference?, _ back: SecureIdVerificationDocumentReference?) -> [Any] {
    [identifier, secureidDate(expiry), files.map(secureidDocument), translations.map(secureidDocument),
     secureidOptional(selfie.map(secureidDocument)), secureidOptional(front.map(secureidDocument)), secureidOptional(back.map(secureidDocument))]
}

private func secureidPages(_ files: [SecureIdVerificationDocumentReference], _ translations: [SecureIdVerificationDocumentReference]) -> [Any] {
    [files.map(secureidDocument), translations.map(secureidDocument)]
}

func secureidValue(_ value: SecureIdValue) -> [Any] {
    switch value {
    case let .personalDetails(v):
        let gender: String
        switch v.gender {
        case .male: gender = "male"
        case .female: gender = "female"
        }
        return ["personalDetails", secureidName(v.latinName), secureidName(v.nativeName), secureidDate(v.birthdate), v.countryCode, v.residenceCountryCode, gender]
    case let .passport(v):
        return ["passport"] + secureidDocuments(v.identifier, v.expiryDate, v.verificationDocuments, v.translations, v.selfieDocument, v.frontSideDocument, nil)
    case let .internalPassport(v):
        return ["internalPassport"] + secureidDocuments(v.identifier, v.expiryDate, v.verificationDocuments, v.translations, v.selfieDocument, v.frontSideDocument, nil)
    case let .driversLicense(v):
        return ["driversLicense"] + secureidDocuments(v.identifier, v.expiryDate, v.verificationDocuments, v.translations, v.selfieDocument, v.frontSideDocument, v.backSideDocument)
    case let .idCard(v):
        return ["idCard"] + secureidDocuments(v.identifier, v.expiryDate, v.verificationDocuments, v.translations, v.selfieDocument, v.frontSideDocument, v.backSideDocument)
    case let .address(v):
        return ["address", v.street1, v.street2, v.city, v.state, v.countryCode, v.postcode]
    case let .passportRegistration(v):
        return ["passportRegistration"] + secureidPages(v.verificationDocuments, v.translations)
    case let .temporaryRegistration(v):
        return ["temporaryRegistration"] + secureidPages(v.verificationDocuments, v.translations)
    case let .utilityBill(v):
        return ["utilityBill"] + secureidPages(v.verificationDocuments, v.translations)
    case let .bankStatement(v):
        return ["bankStatement"] + secureidPages(v.verificationDocuments, v.translations)
    case let .rentalAgreement(v):
        return ["rentalAgreement"] + secureidPages(v.verificationDocuments, v.translations)
    case let .phone(v):
        return ["phone", v.phone]
    case let .email(v):
        return ["email", v.email]
    }
}

private func secureidErrorKey(_ key: SecureIdValueContentErrorKey) -> String {
    switch key {
    case let .value(value): return "value \(value)"
    case let .field(field):
        switch field {
        case let .personalDetails(f): return "personalDetails \(f.rawValue)"
        case let .passport(f): return "passport \(f.rawValue)"
        case let .internalPassport(f): return "internalPassport \(f.rawValue)"
        case let .driversLicense(f): return "driversLicense \(f.rawValue)"
        case let .idCard(f): return "idCard \(f.rawValue)"
        case let .address(f): return "address \(f.rawValue)"
        }
    case let .file(hash): return "file \(secureidHex(hash))"
    case let .files(hashes): return "files \(hashes.map(secureidHex).sorted().joined(separator: " "))"
    case let .translationFile(hash): return "translationFile \(secureidHex(hash))"
    case let .translationFiles(hashes): return "translationFiles \(hashes.map(secureidHex).sorted().joined(separator: " "))"
    case let .selfie(hash): return "selfie \(secureidHex(hash))"
    case let .frontSide(hash): return "frontSide \(secureidHex(hash))"
    case let .backSide(hash): return "backSide \(secureidHex(hash))"
    }
}

private func secureidMetadata(_ metadata: SecureIdEncryptedValueFileMetadata?) -> Any {
    secureidOptional(metadata.map { [secureidHex($0.hash), secureidHex($0.secret)] })
}

func secureidContextValue(_ value: SecureIdValueWithContext) -> [String: Any] {
    ["value": secureidValue(value.value),
     "errors": value.errors.map { [secureidErrorKey($0.key), $0.value] }.sorted { $0[0] < $1[0] },
     "files": value.files.map(secureidMetadata), "translations": value.translations.map(secureidMetadata),
     "selfie": secureidMetadata(value.selfie), "front": secureidMetadata(value.frontSide), "back": secureidMetadata(value.backSide),
     "data": secureidOptional(value.encryptedMetadata.map { [secureidHex($0.valueDataHash), secureidHex($0.decryptedSecret)] }),
     "hash": secureidHex(value.opaqueHash)]
}

private func secureidField(_ value: SecureIdRequestedFormFieldValue) -> [Any] {
    switch value {
    case let .personalDetails(nativeName): return ["personalDetails", nativeName]
    case let .passport(selfie, translation): return ["passport", selfie, translation]
    case let .driversLicense(selfie, translation): return ["driversLicense", selfie, translation]
    case let .idCard(selfie, translation): return ["idCard", selfie, translation]
    case let .internalPassport(selfie, translation): return ["internalPassport", selfie, translation]
    case let .passportRegistration(translation): return ["passportRegistration", translation]
    case .address: return ["address"]
    case let .utilityBill(translation): return ["utilityBill", translation]
    case let .bankStatement(translation): return ["bankStatement", translation]
    case let .rentalAgreement(translation): return ["rentalAgreement", translation]
    case .phone: return ["phone"]
    case .email: return ["email"]
    case let .temporaryRegistration(translation): return ["temporaryRegistration", translation]
    }
}

func observeLinkedSecureidForm(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    let context = SecureIdAccessContext(secret: secureidData(input["secret"]!), id: (input["id"] as! NSNumber).int64Value)
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(secureidData((value as! [Any])[0]))
            })
        }
        var forms: [SecureIdForm] = []
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "form":
                let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value((a[1] as! NSNumber).int32Value),
                                    id: PeerId.Id._internalFromInt64Value((a[2] as! NSNumber).int64Value))
                let signal = requestSecureIdForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peerId,
                                                 scope: a[3] as! String, publicKey: a[4] as! String)
                let outcome = secureidOutcome(signal) { encrypted -> Any in
                    guard let form = decryptedSecureIdForm(context: context, form: encrypted) else { return NSNull() }
                    forms.append(form)
                    return ["peer": form.peerId.id._internalGetInt64Value(), "terms": secureidOptional(encrypted.termsUrl),
                            "fields": form.requestedFields.map { field -> [Any] in
                                switch field {
                                case let .just(value): return ["just", secureidField(value)]
                                case let .oneOf(values): return ["oneOf", values.map(secureidField)]
                                }
                            },
                            "values": form.values.map(secureidContextValue)] as [String: Any]
                }
                trace.append(outcome)
            case "all":
                let outcome = secureidOutcome(getAllSecureIdValues(network: account.network)) { values -> Any in
                    decryptedAllSecureIdValues(context: context, encryptedValues: values).map(secureidContextValue)
                }
                trace.append(outcome)
            case "equal":
                let lhs = forms[a[1] as! Int], rhs = forms[a[2] as! Int]
                trace.append([lhs == rhs, lhs.values == rhs.values])
            case "removeErrors":
                let value = forms[a[1] as! Int].values[a[2] as! Int]
                let keys = value.errors.keys.filter { key in
                    if case .value = key { return true } else { return false }
                }
                let removed = value.withRemovedErrors(Array(keys))
                trace.append([secureidContextValue(removed), removed == value, value.withRemovedErrors([]) == value] as [Any])
            case "user":
                let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value((a[1] as! NSNumber).int64Value))
                trace.append(try host.first(account.postbox.transaction { secureidOptional(($0.getPeer(id) as? TelegramUser)?.firstName) }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
