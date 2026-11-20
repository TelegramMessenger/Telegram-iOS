import Foundation
import XCTest
import TelegramUIPreferences
@testable import ChatTextInputPanelNode

/// Voice dictation in the composer (a locked voice recording written out live, then Edit / Enhance) is on by default
/// (the user, 2026-11-20); Debug Settings ▸ "Chat: voice dictation" turns it off. From 2026-11-18 it was off by default.
final class ChatInputDictationFlagTests: XCTestCase {
    func testDictationIsOnByDefault() {
        XCTAssertTrue(ChatTextInputPanelDictation.isEnabled(settings: .defaultSettings))
    }

    func testTheDebugFlagTurnsItOff() {
        var settings = ExperimentalUISettings.defaultSettings
        settings.chatDictation = false
        XCTAssertFalse(ChatTextInputPanelDictation.isEnabled(settings: settings))
    }

    /// Settings stored by a build where it was off by default hold `"chatDictation": false` (every save writes every
    /// field): that value no longer counts, so those devices get dictation too.
    func testAnOffStoredWhileItWasOffByDefaultNoLongerCounts() throws {
        let encoded = try JSONEncoder().encode(ExperimentalUISettings.defaultSettings)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields = fields.filter { !$0.key.hasPrefix("chatDictation") }
        fields["chatDictation"] = false
        let decoded = try JSONDecoder().decode(ExperimentalUISettings.self, from: try JSONSerialization.data(withJSONObject: fields))
        XCTAssertTrue(ChatTextInputPanelDictation.isEnabled(settings: decoded))
    }

    /// Turned off in Debug Settings now, it stays off across a save and a load.
    func testTurningItOffIsKept() throws {
        var settings = ExperimentalUISettings.defaultSettings
        settings.chatDictation = false
        let decoded = try JSONDecoder().decode(ExperimentalUISettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertFalse(ChatTextInputPanelDictation.isEnabled(settings: decoded))
    }
}
