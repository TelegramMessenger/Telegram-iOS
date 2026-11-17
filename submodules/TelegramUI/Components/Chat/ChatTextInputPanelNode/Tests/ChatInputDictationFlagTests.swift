import XCTest
import TelegramUIPreferences
@testable import ChatTextInputPanelNode

/// Voice dictation in the composer (a voice recording turned into text, then Enhance) is behind Debug Settings ▸
/// "Chat: voice dictation", off by default (the user, 2026-11-18).
final class ChatInputDictationFlagTests: XCTestCase {
    func testDictationIsOffByDefault() {
        XCTAssertFalse(ChatTextInputPanelDictation.isEnabled(settings: .defaultSettings))
    }

    func testTheDebugFlagTurnsItOn() {
        var settings = ExperimentalUISettings.defaultSettings
        settings.chatDictation = true
        XCTAssertTrue(ChatTextInputPanelDictation.isEnabled(settings: settings))
    }
}
