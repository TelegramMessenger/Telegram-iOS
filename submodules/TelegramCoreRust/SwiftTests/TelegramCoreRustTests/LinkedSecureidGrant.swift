#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class GrantCrypto: NSObject, EncryptionProvider {
    let encrypts: Bool
    let keys = Atomic<[String]>(value: [])

    init(encrypts: Bool) {
        self.encrypts = encrypts
    }

    func createBignumContext() -> MTBignumContext { preconditionFailure() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? {
        _ = self.keys.modify { $0 + [publicKey] }
        return self.encrypts ? data : nil
    }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private func grantValue(_ kind: String) -> SecureIdValue {
    let name = SecureIdPersonName(firstName: "a", lastName: "b", middleName: "")
    let date = SecureIdDate(day: 1, month: 2, year: 2000)
    switch kind {
    case "personalDetails":
        return .personalDetails(SecureIdPersonalDetailsValue(latinName: name, nativeName: nil, birthdate: date, countryCode: "AE", residenceCountryCode: "AE", gender: .male))
    case "passport":
        return .passport(SecureIdPassportValue(identifier: "1", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil))
    case "internalPassport":
        return .internalPassport(SecureIdInternalPassportValue(identifier: "1", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil))
    case "driversLicense":
        return .driversLicense(SecureIdDriversLicenseValue(identifier: "1", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil, backSideDocument: nil))
    case "idCard":
        return .idCard(SecureIdIDCardValue(identifier: "1", expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil, backSideDocument: nil))
    case "address":
        return .address(SecureIdAddressValue(street1: "1", street2: "", city: "c", state: "", countryCode: "AE", postcode: ""))
    case "passportRegistration":
        return .passportRegistration(SecureIdPassportRegistrationValue(verificationDocuments: [], translations: []))
    case "temporaryRegistration":
        return .temporaryRegistration(SecureIdTemporaryRegistrationValue(verificationDocuments: [], translations: []))
    case "utilityBill":
        return .utilityBill(SecureIdUtilityBillValue(verificationDocuments: [], translations: []))
    case "bankStatement":
        return .bankStatement(SecureIdBankStatementValue(verificationDocuments: [], translations: []))
    case "rentalAgreement":
        return .rentalAgreement(SecureIdRentalAgreementValue(verificationDocuments: [], translations: []))
    case "phone":
        return .phone(SecureIdPhoneValue(phone: "1"))
    default:
        return .email(SecureIdEmailValue(email: "e"))
    }
}

private func grantPair(_ value: Any) -> SecureIdEncryptedValueFileMetadata {
    let parts = value as! [Any]
    return SecureIdEncryptedValueFileMetadata(hash: secureidData(parts[0]), secret: secureidData(parts[1]))
}

private func grantContextValue(_ input: [String: Any]) -> SecureIdValueWithContext {
    let data = (input["data"] as? [Any]).map { SecureIdEncryptedValueMetadata(valueDataHash: secureidData($0[0]), decryptedSecret: secureidData($0[1])) }
    return SecureIdValueWithContext(value: grantValue(input["type"] as! String), errors: [:],
                                    files: ((input["files"] as? [Any]) ?? []).map(grantPair),
                                    translations: ((input["translations"] as? [Any]) ?? []).map(grantPair),
                                    selfie: input["selfie"].map(grantPair), frontSide: input["front"].map(grantPair),
                                    backSide: input["back"].map(grantPair), encryptedMetadata: data,
                                    opaqueHash: secureidData(input["opaque"]!))
}

private func grantFieldValue(_ input: Any) -> SecureIdRequestedFormFieldValue {
    let parts = input as! [Any]
    let first = parts.count > 1 && (parts[1] as! Bool)
    let second = parts.count > 2 && (parts[2] as! Bool)
    switch parts[0] as! String {
    case "personalDetails": return .personalDetails(nativeName: first)
    case "passport": return .passport(selfie: first, translation: second)
    case "driversLicense": return .driversLicense(selfie: first, translation: second)
    case "idCard": return .idCard(selfie: first, translation: second)
    case "internalPassport": return .internalPassport(selfie: first, translation: second)
    case "passportRegistration": return .passportRegistration(translation: first)
    case "temporaryRegistration": return .temporaryRegistration(translation: first)
    case "utilityBill": return .utilityBill(translation: first)
    case "bankStatement": return .bankStatement(translation: first)
    case "rentalAgreement": return .rentalAgreement(translation: first)
    case "address": return .address
    case "phone": return .phone
    default: return .email
    }
}

private func grantField(_ input: Any) -> SecureIdRequestedFormField {
    let parts = input as! [Any]
    if parts[0] as! String == "oneOf" {
        return .oneOf((parts[1] as! [Any]).map(grantFieldValue))
    }
    return .just(grantFieldValue(parts[1]))
}

func observeLinkedSecureidGrant(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var keys: [String] = []
    var requests: [[UInt8]] = []
    try host.withAccount { _, _ in
        let engine = ScriptedEngine()
        engine.enqueue("account.acceptAuthorization", (input["replies"] as! [String]).map { reply in
            reply.hasPrefix("=") ? .value(secureidData(String(reply.dropFirst()))) : .error(reply)
        })
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "grant":
                let crypto = GrantCrypto(encrypts: a[9] as! Bool)
                let network = Network.makeForTesting(engine: engine, basePath: NSTemporaryDirectory(), encryptionProvider: crypto)
                let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value((a[1] as! NSNumber).int32Value),
                                    id: PeerId.Id._internalFromInt64Value((a[2] as! NSNumber).int64Value))
                let signal = grantSecureIdAccess(network: network, peerId: peerId, publicKey: a[3] as! String, scope: a[4] as! String,
                                                 opaquePayload: secureidData(a[5]), opaqueNonce: secureidData(a[6]),
                                                 values: (a[7] as! [[String: Any]]).map(grantContextValue),
                                                 requestedFields: (a[8] as! [Any]).map(grantField))
                trace.append(secureidOutcome(signal))
                keys.append(contentsOf: crypto.keys.with { $0 })
            case "open":
                let context = SecureIdValueAccessContext(secret: secureidData(a[3]), id: 0)
                let data = decryptedSecureValueData(context: context, encryptedData: secureidData(a[1]), decryptedDataHash: secureidData(a[2]))
                trace.append(secureidOptional(data.flatMap { try? JSONSerialization.jsonObject(with: $0) }))
            default:
                preconditionFailure()
            }
        }
        requests = engine.payloads("account.acceptAuthorization").map { [UInt8]($0) }
    }
    return ["trace": trace, "keys": keys, "requests": requests] as [String: Any]
}
#endif
