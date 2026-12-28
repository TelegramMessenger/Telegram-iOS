#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func secureidText(_ value: Any) -> String {
    var units = (value as! [NSNumber]).map { $0.uint16Value as unichar }
    return NSString(characters: &units, length: units.count) as String
}

func observeLinkedZ8dSecureidText(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        engine.enqueue("account.saveSecureValue", [.error("APP_VERSION_OUTDATED")])
        engine.enqueue("account.deleteSecureValue", [.error("UNEXPECTED_DELETE")])
        let text = secureidText(input["text"]!)
        let value: SecureIdValue
        if input["type"] as! String == "address" {
            value = .address(SecureIdAddressValue(street1: text, street2: "", city: "Dubai", state: "DU", countryCode: "AE", postcode: "00000"))
        } else {
            value = .passport(SecureIdPassportValue(identifier: text, expiryDate: nil, verificationDocuments: [], translations: [], selfieDocument: nil, frontSideDocument: nil))
        }
        let context = SecureIdAccessContext(secret: Data((0 ..< 32).map { UInt8($0) }), id: 5)
        let failure = Atomic<String?>(value: nil)
        let signal = saveSecureIdValue(postbox: account.postbox, network: account.network, context: context, value: value, uploadedFiles: [:])
        |> mapError { error -> SaveSecureIdValueError in
            _ = failure.swap(String(describing: error))
            return error
        }
        let completed = try host.terminal(signal)
        result = [
            "completed": completed,
            "error": failure.with { $0 } as Any,
            "saves": engine.payloads("account.saveSecureValue").count,
            "deletes": engine.payloads("account.deleteSecureValue").count
        ]
    }
    return result
}
#endif
