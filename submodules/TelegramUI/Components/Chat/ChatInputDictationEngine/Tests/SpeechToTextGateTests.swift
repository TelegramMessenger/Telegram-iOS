import Foundation
import XCTest
import ChatInputDictationEngine

/// The guide of 2026-11-24, §2.1: the `speech_to_text` app config key gates all on-device speech, with the server's list
/// holding at least one tinyasr model.
final class SpeechToTextGateTests: XCTestCase {
    /// `enabled` (everyone), `premium` (Premium users only), `disabled`; absent: enabled; a boolean or a number, by its
    /// truth (`testABooleanOrNumberValueCounts`; 1 read as disabled until 2026-11-25); any other value: disabled.
    func testTheAppConfigValue() {
        XCTAssertEqual(SpeechToTextGate(appConfigValue: nil), .enabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: "enabled"), .enabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: "premium"), .premium)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: "disabled"), .disabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: "beta"), .disabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: 1), .enabled)
    }

    func testWhoItAllows() {
        XCTAssertTrue(SpeechToTextGate.enabled.allows(isPremium: false))
        XCTAssertTrue(SpeechToTextGate.enabled.allows(isPremium: true))
        XCTAssertTrue(SpeechToTextGate.premium.allows(isPremium: true))
        XCTAssertFalse(SpeechToTextGate.premium.allows(isPremium: false))
        XCTAssertFalse(SpeechToTextGate.disabled.allows(isPremium: true))
    }

    /// Voice messages follow it too: the gate closed, Transcribe is the server's (or, in a secret chat, nothing).
    func testTheMessageGateFollowsIt() {
        XCTAssertFalse(LocalMessageTranscriptionGate.isEnabled(setting: true, killswitchValue: nil, speechToTextAllows: false, modelsAvailable: true, deviceSupported: true))
        XCTAssertTrue(LocalMessageTranscriptionGate.isEnabled(setting: true, killswitchValue: nil, speechToTextAllows: true, modelsAvailable: true, deviceSupported: true))
    }

    /// A list with tinylid and the VAD but no tinyasr model offers no speech (§2.1: "at least one tinyasr model").
    func testAListWithoutARecognizerOffersNoSpeech() {
        let markers = Array(SpeechModelCatalogTests.serverRecords.prefix(2))
        XCTAssertFalse(SpeechModelCatalog(records: markers).offersSpeech)
        XCTAssertTrue(SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords).offersSpeech)
        XCTAssertFalse(SpeechModelCatalog(records: Array(SpeechModelCatalogTests.serverRecords.dropFirst())).offersSpeech)
    }

    /// The guide of 2026-11-24, §8.3: a secret chat's voice messages are always transcribed on the device, whatever the
    /// switch says, and never by the server; where the device can't, there is no Transcribe at all (the bubbles).
    func testASecretChatIsAlwaysLocal() {
        XCTAssertTrue(LocalMessageTranscriptionGate.isEnabled(setting: false, isSecretChat: true, killswitchValue: nil, speechToTextAllows: true, modelsAvailable: true, deviceSupported: true))
        XCTAssertFalse(LocalMessageTranscriptionGate.isEnabled(setting: false, isSecretChat: false, killswitchValue: nil, speechToTextAllows: true, modelsAvailable: true, deviceSupported: true))
        XCTAssertFalse(LocalMessageTranscriptionGate.isEnabled(setting: false, isSecretChat: true, killswitchValue: nil, speechToTextAllows: true, modelsAvailable: true, deviceSupported: false))
        XCTAssertFalse(LocalMessageTranscriptionGate.isEnabled(setting: true, isSecretChat: true, killswitchValue: nil, speechToTextAllows: false, modelsAvailable: true, deviceSupported: true))
    }

    /// The review of phase 4, finding 2 (the guide's §8.3: no Premium, trial or cooldown on the device's path): a free
    /// user's trial cooldown locks Transcribe only where the server would run it; on the device's path (a secret chat,
    /// or the switch on) the button and the text it brings stay reachable.
    func testTheTrialCooldownNeverLocksTheDevicesPath() {
        XCTAssertTrue(LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: false, hasText: false, cooldownUntil: 200, now: 100))
        XCTAssertFalse(LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: true, hasText: false, cooldownUntil: 200, now: 100))
        XCTAssertFalse(LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: false, hasText: true, cooldownUntil: 200, now: 100))
        XCTAssertFalse(LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: false, hasText: false, cooldownUntil: 50, now: 100))
        XCTAssertFalse(LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: false, hasText: false, cooldownUntil: nil, now: 100))
    }

    /// The user, 2026-11-25: the server may send `speech_to_text` as a boolean or a number. False or 0 hides everything
    /// about speech to text, as "disabled" does; true or 1 is "enabled" (it read as disabled: any value not a string).
    func testABooleanOrNumberValueCounts() {
        XCTAssertEqual(SpeechToTextGate(appConfigValue: false), .disabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: NSNumber(value: 0)), .disabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: 0.0), .disabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: true), .enabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: NSNumber(value: 1)), .enabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: 1.0), .enabled)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: "premium"), .premium)
        XCTAssertEqual(SpeechToTextGate(appConfigValue: [String: Any]()), .disabled)
    }
}
