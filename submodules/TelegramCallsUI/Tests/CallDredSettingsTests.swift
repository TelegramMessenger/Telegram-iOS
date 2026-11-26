import XCTest
@testable import TelegramCallsUI

// Opus DRED in 1:1 calls (docs/superpowers/specs/2026-11-26-opus-dred-p2p-calls-design.md): the call's JSON parameters
// switch it (`audio_dred`, absent or true: on), and Debug Settings ▸ "Calls: DRED" overrides them by writing the key.
final class CallDredSettingsTests: XCTestCase {
    private func object(_ json: String?) -> [String: Any]? {
        guard let json, let data = json.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // Only a JSON boolean counts, as tgcalls' getCustomParameterBoolDefaultTrue (json11's is_bool()) reads it.
    func testServerValue() {
        XCTAssertNil(CallDredSettings.serverValue(customParameters: nil))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "{}"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "not json"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "[true]"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":1}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":0}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":"false"}"#))
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":true}"#), true)
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":false,"other":1}"#), false)
    }

    func testRequestedIsOnByDefault() {
        XCTAssertTrue(CallDredSettings.requested(customParameters: nil, debugOverride: nil))
        XCTAssertTrue(CallDredSettings.requested(customParameters: "{}", debugOverride: nil))
        XCTAssertTrue(CallDredSettings.requested(customParameters: "not json", debugOverride: nil))
        XCTAssertTrue(CallDredSettings.requested(customParameters: #"{"audio_dred":0}"#, debugOverride: nil))
        XCTAssertTrue(CallDredSettings.requested(customParameters: #"{"audio_dred":true}"#, debugOverride: nil))
        XCTAssertFalse(CallDredSettings.requested(customParameters: #"{"audio_dred":false}"#, debugOverride: nil))
    }

    func testTheOverrideWins() {
        for parameters in [nil, "{}", "not json", #"{"audio_dred":true}"#, #"{"audio_dred":false}"#] {
            XCTAssertTrue(CallDredSettings.requested(customParameters: parameters, debugOverride: true))
            XCTAssertFalse(CallDredSettings.requested(customParameters: parameters, debugOverride: false))
        }
    }

    // Without an override the engine gets the server's parameters untouched.
    func testNoOverrideKeepsTheParameters() {
        XCTAssertNil(CallDredSettings.customParameters(nil, debugOverride: nil))
        XCTAssertEqual(CallDredSettings.customParameters("not json", debugOverride: nil), "not json")
        let json = #"{"network_use_mtproto":true,"audio_dred":false}"#
        XCTAssertEqual(CallDredSettings.customParameters(json, debugOverride: nil), json)
    }

    // The override is written into the parameters the engine reads, whatever the server sent (Review Focus 4), and the
    // engine then reads what `requested` says.
    func testTheOverrideIsWrittenIntoTheParameters() {
        for value in [true, false] {
            for parameters in [nil, "", "not json", "[1]", "{}", #"{"audio_dred":true}"#, #"{"audio_dred":false}"#] {
                let written = CallDredSettings.customParameters(parameters, debugOverride: value)
                XCTAssertEqual(self.object(written)?["audio_dred"] as? Bool, value, "\(parameters ?? "nil")")
                XCTAssertEqual(CallDredSettings.serverValue(customParameters: written), value)
            }
        }
        let written = self.object(CallDredSettings.customParameters(#"{"network_use_mtproto":true,"inline_conference":"abc","n":5}"#, debugOverride: false))
        XCTAssertEqual(written?["network_use_mtproto"] as? Bool, true)
        XCTAssertEqual(written?["inline_conference"] as? String, "abc")
        XCTAssertEqual(written?["n"] as? Int, 5)
        XCTAssertEqual(written?["audio_dred"] as? Bool, false)
    }

    func testLogLine() {
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: nil, debugOverride: nil, weightsSize: 1998208),
            "Opus DRED (1:1): server audio_dred absent, override none, weights 1998208 bytes"
        )
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: #"{"audio_dred":false}"#, debugOverride: true, weightsSize: nil),
            "Opus DRED (1:1): server audio_dred false, override on, weights none"
        )
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: #"{"audio_dred":true}"#, debugOverride: false, weightsSize: nil),
            "Opus DRED (1:1): server audio_dred true, override off, weights none"
        )
    }
}
