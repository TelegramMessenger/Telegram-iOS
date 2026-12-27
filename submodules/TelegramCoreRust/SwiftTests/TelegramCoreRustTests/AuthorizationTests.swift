import XCTest
import Postbox
@testable import TelegramCore

final class AuthorizationTests: XCTestCase {
    func testAuthorizationCodePostboxRoundTrip() throws {
        try replay("auth", where: { $0["operation"] as? String == "code" }, evaluate: observeAuthorizationCodePostboxRoundTrip)
    }

    func observeAuthorizationCodePostboxRoundTrip(_ input: [String: Any]) throws -> Any {
        let fields = try XCTUnwrap(input["fields"] as? [String: Any])
        let stored = PostboxEncoder()
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            if let value = value as? Int32 {
                stored.encodeInt32(value, forKey: key)
            } else {
                stored.encodeString(try XCTUnwrap(value as? String), forKey: key)
            }
        }
        let code = AuthorizationCode(decoder: PostboxDecoder(buffer: stored.makeReadBufferAndReset()))
        let decoded: (kind: String, value: String)
        switch code {
        case let .phoneCode(value):
            decoded = ("phoneCode", value)
        case let .emailVerification(.emailCode(value)):
            decoded = ("emailCode", value)
        case let .emailVerification(.appleToken(value)):
            decoded = ("appleToken", value)
        case let .emailVerification(.googleToken(value)):
            decoded = ("googleToken", value)
        }
        let encoder = PostboxEncoder()
        code.encode(encoder)
        let encoded = PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
        let type = try XCTUnwrap(encoded.decodeOptionalInt32ForKey("t"))
        let value = try XCTUnwrap(encoded.decodeOptionalStringForKey("c"))
        let encodedFields: [String: Any] = ["t": type, "c": value]
        return ["kind": decoded.kind, "value": decoded.value, "encoded": encodedFields] as [String: Any]
    }

    func testSIMSignUpFlags() throws {
        try replay("auth", where: { $0["operation"] as? String == "simCheckRequired" }, evaluate: observeSIMSignUpFlags)
    }

    func observeSIMSignUpFlags(_ input: [String: Any]) throws -> Any {
        let flags = try XCTUnwrap(input["flags"] as? Int32)
        return ["required": authorizationSignUpSimCheckRequired(flags: flags)]
    }
}
