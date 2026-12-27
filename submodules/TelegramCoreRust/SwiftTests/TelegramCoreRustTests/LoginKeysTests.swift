import Foundation
import XCTest
@testable import TelegramCore

final class LoginKeysTests: XCTestCase {
    func testStoredLoginKeyCoding() throws {
        try replay("login-keys", where: { $0["cipher"] as? String != "sealFails" }, evaluate: observeLoginKeys)
    }
}

private func normalizedKeyJSON(_ data: Data) throws -> Any {
    func normalize(_ value: Any) -> Any {
        if let object = value as? [String: Any] { return object.mapValues(normalize) }
        if let array = value as? [Any] { return array.map(normalize) }
        if let number = value as? NSNumber { return number.stringValue }
        return value
    }
    return normalize(try JSONSerialization.jsonObject(with: data))
}

private func observeLoginKeys(_ input: [String: Any]) throws -> Any {
    if input["operation"] as? String == "makeDatacenterKey" {
        let key = AccountBackupData.DatacenterKey(
            id: input["id"] as! Int32,
            keyId: Int64(input["keyId"] as! String)!,
            key: Data(base64Encoded: input["key"] as! String)!
        )
        return try normalizedKeyJSON(JSONEncoder().encode(key))
    }
    let mode = input["cipher"] as! String
    let token = Data([0xF0, 0x0D])
    var sealInputs: [Data] = []
    var openInputs: [String] = []
    let cipher = LoginKeyCipher(seal: { data in
        sealInputs.append(data)
        return mode == "sealFails" ? nil : token
    }, open: { data in
        openInputs.append(data.base64EncodedString())
        guard mode == "open", data == token, let secrets = input["secrets"] as? String else { return nil }
        return Data(secrets.utf8)
    })
    let decoder = JSONDecoder()
    let encoder = JSONEncoder()
    if mode != "absent" {
        let selected = mode == "noCipher" ? nil : cipher
        decoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: selected, seals: false)
        encoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: selected, seals: input["seals"] as? Bool ?? true)
    }
    let outerDecoder = JSONDecoder()
    let outerEncoder = JSONEncoder()
    func nestedBytes(_ encoded: Data) throws -> Data? {
        try outerDecoder.decode([String: Data?].self, from: encoded)["data"] ?? nil
    }
    if input["operation"] as? String == "compare" {
        func decode(_ text: String) throws -> AccountBackupDataAttribute {
            let encoded = try outerEncoder.encode(["data": Data(text.utf8)])
            return try decoder.decode(AccountBackupDataAttribute.self, from: encoded)
        }
        let left = try decode(input["left"] as! String)
        let right = try decode(input["right"] as! String)
        return ["equal": left == right, "leftSealed": left.isSealed, "rightSealed": right.isSealed]
    }
    if input["operation"] as? String == "encode" {
        let backup = try (input["backup"] as? String).map { try outerDecoder.decode(AccountBackupData.self, from: Data($0.utf8)) }
        let encoded = try encoder.encode(AccountBackupDataAttribute(data: backup))
        let nested = try nestedBytes(encoded)
        return ["nested": try nested.map(normalizedKeyJSON) ?? NSNull(),
                "sealInputs": try sealInputs.map(normalizedKeyJSON)] as [String: Any]
    }
    let original = (input["nested"] as? String).map { Data($0.utf8) }
    let outer: Any
    if let original { outer = ["data": original.base64EncodedString()] } else { outer = input["outer"] ?? [:] }
    let decoded = try decoder.decode(AccountBackupDataAttribute.self, from: JSONSerialization.data(withJSONObject: outer))
    let rewritten = try nestedBytes(encoder.encode(decoded))
    let form: String
    switch decoded.stored {
    case .plain?: form = "plain"
    case .sealed?: form = "sealed"
    case .unreadable?: form = "unreadable"
    case nil: form = "none"
    }
    return ["form": form, "identity": try decoded.identity.map { try normalizedKeyJSON(outerEncoder.encode($0)) } ?? NSNull(),
            "data": try decoded.data.map { try normalizedKeyJSON(outerEncoder.encode($0)) } ?? NSNull(),
            "openInputs": openInputs, "sealCalls": sealInputs.count, "preserved": rewritten == original] as [String: Any]
}
