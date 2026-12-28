#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func saveReference(_ value: Any) -> SecureIdVerificationDocumentReference {
    let fields = value as! [String: Any]
    if let remote = fields["remote"] as? [Any] {
        let numbers = remote.prefix(5).map { ($0 as! NSNumber).int64Value }
        return .remote(SecureIdFileReference(id: numbers[0], accessHash: numbers[1], size: numbers[2], datacenterId: Int32(numbers[3]), timestamp: Int32(numbers[4]),
                                             fileHash: secureidData(remote[5]), encryptedSecret: secureidData(remote[6])))
    }
    let uploaded = fields["uploaded"] as! [Any]
    return .uploaded(UploadedSecureIdFile(id: (uploaded[0] as! NSNumber).int64Value, parts: (uploaded[1] as! NSNumber).int32Value, md5Checksum: uploaded[2] as! String,
                                          fileHash: secureidData(uploaded[3]), encryptedSecret: secureidData(uploaded[4])))
}

private func saveDate(_ value: Any?) -> SecureIdDate? {
    (value as? [NSNumber]).map { SecureIdDate(day: $0[0].int32Value, month: $0[1].int32Value, year: $0[2].int32Value) }
}

private func saveName(_ value: Any?) -> SecureIdPersonName? {
    (value as? [String]).map { SecureIdPersonName(firstName: $0[0], lastName: $0[1], middleName: $0[2]) }
}

private func saveValue(_ input: Any) -> SecureIdValue {
    let fields = input as! [String: Any]
    let files = (fields["files"] as? [Any] ?? []).map(saveReference)
    let translations = (fields["translations"] as? [Any] ?? []).map(saveReference)
    let selfie = (fields["selfie"] as? [String: Any]).map(saveReference)
    let front = (fields["front"] as? [String: Any]).map(saveReference)
    let back = (fields["back"] as? [String: Any]).map(saveReference)
    let identifier = fields["number"] as? String ?? ""
    let expiry = saveDate(fields["expiry"])
    let text = fields["text"] as? [String] ?? []
    switch fields["type"] as! String {
    case "personalDetails":
        return .personalDetails(SecureIdPersonalDetailsValue(latinName: saveName(fields["latin"])!, nativeName: saveName(fields["native"]), birthdate: saveDate(fields["birth"])!,
                                                             countryCode: text[0], residenceCountryCode: text[1], gender: text[2] == "male" ? .male : .female))
    case "passport":
        return .passport(SecureIdPassportValue(identifier: identifier, expiryDate: expiry, verificationDocuments: files, translations: translations, selfieDocument: selfie, frontSideDocument: front))
    case "internalPassport":
        return .internalPassport(SecureIdInternalPassportValue(identifier: identifier, expiryDate: expiry, verificationDocuments: files, translations: translations, selfieDocument: selfie, frontSideDocument: front))
    case "driversLicense":
        return .driversLicense(SecureIdDriversLicenseValue(identifier: identifier, expiryDate: expiry, verificationDocuments: files, translations: translations, selfieDocument: selfie, frontSideDocument: front, backSideDocument: back))
    case "idCard":
        return .idCard(SecureIdIDCardValue(identifier: identifier, expiryDate: expiry, verificationDocuments: files, translations: translations, selfieDocument: selfie, frontSideDocument: front, backSideDocument: back))
    case "address":
        return .address(SecureIdAddressValue(street1: text[0], street2: text[1], city: text[2], state: text[3], countryCode: text[4], postcode: text[5]))
    case "passportRegistration":
        return .passportRegistration(SecureIdPassportRegistrationValue(verificationDocuments: files, translations: translations))
    case "temporaryRegistration":
        return .temporaryRegistration(SecureIdTemporaryRegistrationValue(verificationDocuments: files, translations: translations))
    case "utilityBill":
        return .utilityBill(SecureIdUtilityBillValue(verificationDocuments: files, translations: translations))
    case "bankStatement":
        return .bankStatement(SecureIdBankStatementValue(verificationDocuments: files, translations: translations))
    case "rentalAgreement":
        return .rentalAgreement(SecureIdRentalAgreementValue(verificationDocuments: files, translations: translations))
    case "phone":
        return .phone(SecureIdPhoneValue(phone: text[0]))
    default:
        return .email(SecureIdEmailValue(email: text[0]))
    }
}

private func saveKey(_ value: Any) -> SecureIdValueKey {
    SecureIdValueKey(rawValue: (value as! NSNumber).int32Value)!
}

func observeLinkedSecureidSave(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
        var phonePayload: SecureIdPreparePhoneVerificationPayload?
        var emailPayload: SecureIdPrepareEmailVerificationPayload?
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "save":
                let value = saveValue(a[1])
                var uploaded: [Data: Data] = [:]
                for pair in a[2] as! [[Any]] { uploaded[secureidData(pair[0])] = secureidData(pair[1]) }
                var references: [SecureIdFileReference] = []
                let signal = saveSecureIdValue(postbox: account.postbox, network: account.network, context: context, value: value, uploadedFiles: uploaded)
                let outcome = secureidOutcome(signal) { saved -> Any in
                    references = saved.value.fileReferences.compactMap { if case let .remote(file) = $0 { return file } else { return nil } }
                    return secureidContextValue(saved)
                }
                account.postbox.mediaBox.dataQueue.sync {}
                let stored = try references.map { file -> Any in
                    let data = try host.first(account.postbox.mediaBox.resourceData(SecureFileMediaResource(file: file)))
                    if !data.complete { return NSNull() }
                    return secureidHex(try Data(contentsOf: URL(fileURLWithPath: data.path)))
                }
                trace.append([outcome, stored] as [Any])
            case "delete":
                let keys = Set((a[1] as! [Any]).map(saveKey))
                trace.append(secureidOutcome(deleteSecureIdValues(network: account.network, keys: keys)))
            case "open":
                let hash = secureidData(a[2])
                guard let valueContext = decryptedSecureValueAccessContext(context: context, encryptedSecret: secureidData(a[3]), decryptedDataHash: hash),
                      let data = decryptedSecureValueData(context: valueContext, encryptedData: secureidData(a[1]), decryptedDataHash: hash) else {
                    trace.append(NSNull())
                    continue
                }
                trace.append(try JSONSerialization.jsonObject(with: data, options: []))
            case "equal":
                let lhs = saveValue(a[1]), rhs = saveValue(a[2])
                trace.append([lhs == rhs, rhs == lhs])
            case "describe":
                let value = saveValue(a[1])
                let additional = extractSecureIdValueAdditionalData(value)
                trace.append([value.key.rawValue, value.fileReferences.count, additional.nativeNames, additional.selfie, additional.translation] as [Any])
            case "preparePhone":
                trace.append(secureidOutcome(secureIdPreparePhoneVerification(network: account.network, value: SecureIdPhoneValue(phone: a[1] as! String)), (a[2] as! NSNumber).doubleValue) { payload -> Any in
                    phonePayload = payload
                    return [String(describing: payload.type), secureidOptional(payload.nextType.map { String(describing: $0) }), secureidOptional(payload.timeout)] as [Any]
                })
            case "commitPhone":
                let signal = secureIdCommitPhoneVerification(postbox: account.postbox, network: account.network, context: context, payload: phonePayload!, code: a[1] as! String)
                trace.append(secureidOutcome(signal) { secureidContextValue($0) })
            case "prepareEmail":
                trace.append(secureidOutcome(secureIdPrepareEmailVerification(network: account.network, value: SecureIdEmailValue(email: a[1] as! String))) { payload -> Any in
                    emailPayload = payload
                    return payload.length
                })
            case "commitEmail":
                let signal = secureIdCommitEmailVerification(postbox: account.postbox, network: account.network, context: context, payload: emailPayload!, code: a[1] as! String)
                trace.append(secureidOutcome(signal) { secureidContextValue($0) })
            case "config":
                trace.append(secureidOutcome(secureIdConfiguration(postbox: account.postbox, network: account.network)) { $0.nativeLanguageByCountry })
            case "accessContext":
                let empty = generateSecureIdValueEmptyAccessContext()!
                let first = generateSecureIdValueAccessContext()!
                let second = generateSecureIdValueAccessContext()!
                trace.append([secureidHex(empty.secret), empty.id, secureidHex(first.secret), first.id, secureidHex(sha512Digest(first.secret)),
                              first == first, first == second, first == SecureIdValueAccessContext(secret: first.secret, id: first.id &+ 1)] as [Any])
            case "access":
                let signal = TelegramEngine(account: account).secureId.accessSecureId(password: a[1] as! String)
                trace.append(secureidOutcome(signal))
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
