import XCTest
@testable import ChatInputDictation

/// When a group call offers "Live Captions" (spec 2026-12-07): on-device speech offered, no killswitch, a call that
/// is neither a broadcast listener's nor a stream.
final class CallCaptionsAvailabilityTests: XCTestCase {
    func testOfferedOnlyWhenEverythingAllowsIt() {
        XCTAssertTrue(ChatInputDictationCallCaptions.isOffered(speechOffered: true, killswitchPresent: false, isBroadcastMode: false, isStream: false))
    }

    func testEachConditionAloneTakesItAway() {
        XCTAssertFalse(ChatInputDictationCallCaptions.isOffered(speechOffered: false, killswitchPresent: false, isBroadcastMode: false, isStream: false))
        XCTAssertFalse(ChatInputDictationCallCaptions.isOffered(speechOffered: true, killswitchPresent: true, isBroadcastMode: false, isStream: false))
        XCTAssertFalse(ChatInputDictationCallCaptions.isOffered(speechOffered: true, killswitchPresent: false, isBroadcastMode: true, isStream: false))
        XCTAssertFalse(ChatInputDictationCallCaptions.isOffered(speechOffered: true, killswitchPresent: false, isBroadcastMode: false, isStream: true))
    }

    /// Where someone the captions know nothing of starts: the last dictation language, the keyboards' (past emoji), the
    /// system's, as labels, each once.
    func testTheStartLanguagesAreTheUsersInOrder() {
        XCTAssertEqual(ChatInputDictationLanguages.callCaptionStartLanguages(lastDictationLanguage: "uk", keyboards: ["ru-RU", "emoji", "en-US", "uk-UA"], systemLanguage: "en-GB"), ["uk", "ru", "en"])
        XCTAssertEqual(ChatInputDictationLanguages.callCaptionStartLanguages(lastDictationLanguage: nil, keyboards: [], systemLanguage: "pt-BR"), ["pt"])
        XCTAssertEqual(ChatInputDictationLanguages.callCaptionStartLanguages(lastDictationLanguage: nil, keyboards: [], systemLanguage: nil), [])
    }

    func testTheKillswitchKey() {
        XCTAssertEqual(ChatInputDictationCallCaptions.killswitchKey, "ios_killswitch_disable_call_captions")
    }
}
